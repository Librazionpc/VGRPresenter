import QtQuick
import VGRPresenterUI

Item {
    id: root
    // Holds no room of its own wherever it is declared: the card lives on the window's overlay.
    visible: false

    property bool open: false

    // The card does Esc = cancel, Enter = Add, and stacks above whatever dialog is already up.
    function accept() {
        root.applied({
            format: root.format,
            style: root.style,
            showSeconds: root.showSeconds,
            showDate: root.showDate,
            color: root.tint,
            background: root.background
        })
    }
    onOpenChanged: root.open ? card.open() : card.close()

    property string format: "12"
    property string style: "digital"
    property bool showSeconds: true
    property bool showDate: false
    // The digits' / hands' colour, and whether the clock sits in a dark box or on nothing (transparent - the canvas
    // shows that over its checkerboard, and it renders out transparent).
    property string tint: "#9b8ff5"
    property string background: "dark"       // "dark" | "none"
    readonly property var tints: ["#9b8ff5", "#ffffff", "#ff4d3d", "#2ecc71", "#f1c40f", "#3b82f6"]

    // { format, style, showSeconds, showDate, color, background } — the consumer decides what
    // a "clock" canvas item does with it.
    signal applied(var config)
    signal cancelled()

    LiveClock {
        id: previewClock
        running: root.open
    }

    // A captioned row of chips, one of which is on.
    component ChipChoice: Column {
        id: chipChoice
        property string caption: ""
        property var choices: []
        property string current: ""
        signal picked(string key)
        spacing: 8

        FieldCaption { text: chipChoice.caption }
        Row {
            spacing: Theme.space2
            Repeater {
                model: chipChoice.choices
                delegate: SelectableChip {
                    required property var modelData
                    label: modelData.label
                    selected: chipChoice.current === modelData.key
                    onPicked: chipChoice.picked(modelData.key)
                }
            }
        }
    }

    ModalCard {
        id: card
        objectName: "selfTestClockModal"
        title: qsTr("Add clock")
        subtitle: qsTr("A live clock for this slide.")
        cardWidth: 480
        saveText: qsTr("Add Clock")
        onAccepted: root.accept()
        onCancelled: root.cancelled()

        // Live preview — ticks for real via previewClock above, so what
        // you see here is exactly what the canvas item will show.
        Rectangle {
            width: parent.width
            height: 90
            radius: Theme.radiusLg
            color: root.background === "none" ? Theme.surface : Theme.windowBg
            border.color: Theme.borderSubtle
            border.width: 1
            clip: true

            // "None" is shown the way the canvas shows transparency: a checkerboard.
            Grid {
                visible: root.background === "none"
                anchors.fill: parent
                columns: Math.ceil(parent.width / 10)
                Repeater {
                    model: Math.ceil(parent.width / 10) * 9
                    delegate: Rectangle {
                        required property int index
                        readonly property int perRow: parent.columns
                        width: 10; height: 10
                        color: (Math.floor(index / perRow) + (index % perRow)) % 2 === 0 ? "#1c1e29" : Theme.panelBg
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                color: root.tint
                font.family: Theme.fontFamily
                font.pixelSize: 32
                font.weight: Font.DemiBold
                text: previewClock.formatClock(previewClock.now, root.format === "12", root.showSeconds)
            }
        }

        FormSection {
            width: parent.width
            title: qsTr("Clock")

            ChipChoice {
                caption: qsTr("Format")
                choices: [{ key: "12", label: qsTr("12-hour") }, { key: "24", label: qsTr("24-hour") }]
                current: root.format
                onPicked: (key) => root.format = key
            }
            ChipChoice {
                caption: qsTr("Style")
                choices: [{ key: "digital", label: qsTr("Digital") }, { key: "analog", label: qsTr("Analog") }]
                current: root.style
                onPicked: (key) => root.style = key
            }

            // Toggles — "Show seconds" / "Show date".
            Repeater {
                model: [
                    { key: "seconds", label: qsTr("Show seconds") },
                    { key: "date", label: qsTr("Show date") }
                ]
                delegate: Item {
                    id: toggleRow
                    required property var modelData
                    width: parent.width
                    height: 24

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: toggleRow.modelData.label
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                    }

                    ToggleSwitch {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 44
                        height: 24
                        checked: toggleRow.modelData.key === "seconds" ? root.showSeconds : root.showDate
                        onToggled: {
                            if (toggleRow.modelData.key === "seconds")
                                root.showSeconds = !root.showSeconds
                            else
                                root.showDate = !root.showDate
                        }
                    }
                }
            }
        }

        FormSection {
            width: parent.width
            title: qsTr("Look")

            Column {
                spacing: 8
                FieldCaption { text: qsTr("Colour") }
                Row {
                    spacing: 10
                    Repeater {
                        model: root.tints
                        delegate: Rectangle {
                            id: tintDot
                            required property string modelData
                            readonly property bool active: root.tint === modelData

                            width: 28
                            height: 28
                            radius: 14
                            color: modelData
                            border.width: tintDot.active ? 2 : 1
                            border.color: tintDot.active ? Theme.accent : Theme.borderSubtle

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.tint = tintDot.modelData
                            }
                        }
                    }
                }
            }
            ChipChoice {
                caption: qsTr("Background")
                choices: [{ key: "dark", label: qsTr("Dark box") }, { key: "none", label: qsTr("None (transparent)") }]
                current: root.background
                onPicked: (key) => root.background = key
            }
        }
    }
}
