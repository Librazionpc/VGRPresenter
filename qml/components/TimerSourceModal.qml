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
            mode: root.mode,
            durationSeconds: root.durationSeconds,
            autoStart: root.autoStart,
            showOnStage: root.showOnStage
        })
    }
    onOpenChanged: root.open ? card.open() : card.close()

    // "countdown" | "countup" | "timeofday"
    property string mode: "countdown"
    property int hh: 0
    property int mm: 5
    property int ss: 0
    property bool autoStart: true
    property bool showOnStage: false

    readonly property int durationSeconds: root.hh * 3600 + root.mm * 60 + root.ss

    signal applied(var config)
    signal cancelled()

    function clamp(v, lo, hi) {
        return Math.max(lo, Math.min(hi, v))
    }
    function pad(n) {
        return n < 10 ? "0" + n : String(n)
    }

    ModalCard {
        id: card
        objectName: "selfTestTimerModal"
        title: qsTr("Add timer")
        subtitle: qsTr("A countdown or counting clock for this slide.")
        cardWidth: 500
        saveText: qsTr("Add Timer")
        onAccepted: root.accept()
        onCancelled: root.cancelled()

        Column {
            width: parent.width
            spacing: 8

            SectionLabel { text: qsTr("Mode") }

            Row {
                id: modeRow
                width: parent.width
                spacing: 10

                Repeater {
                    model: [
                        { key: "countdown", label: qsTr("Countdown"), note: qsTr("Down to zero") },
                        { key: "countup", label: qsTr("Count up"), note: qsTr("From zero") },
                        { key: "timeofday", label: qsTr("Time of day"), note: qsTr("To a set time") }
                    ]
                    delegate: ChoiceCard {
                        id: modeCard
                        required property var modelData
                        width: (modeRow.width - modeRow.spacing * 2) / 3
                        height: 54
                        title: modeCard.modelData.label
                        note: modeCard.modelData.note
                        selected: root.mode === modeCard.modelData.key
                        onPicked: root.mode = modeCard.modelData.key
                    }
                }
            }
        }

        FormSection {
            width: parent.width
            title: root.mode === "timeofday" ? qsTr("Time of day") : qsTr("Duration")

            Row {
                spacing: 8

                Repeater {
                    model: [
                        { key: "hh", label: qsTr("HH"), value: root.hh, max: 23 },
                        { key: "mm", label: qsTr("MM"), value: root.mm, max: 59 },
                        { key: "ss", label: qsTr("SS"), value: root.ss, max: 59 }
                    ]
                    delegate: Rectangle {
                        id: fieldBox
                        required property var modelData
                        readonly property bool focused: numInput.activeFocus

                        width: 72
                        height: 54
                        radius: Theme.radiusMd
                        color: fieldBox.focused ? Qt.alpha(Theme.accent, 0.12) : Theme.inset
                        border.color: fieldBox.focused ? Theme.accent : Theme.borderSubtle
                        border.width: fieldBox.focused ? 2 : 1
                        Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                        Column {
                            anchors.centerIn: parent
                            spacing: 2

                            TextInput {
                                id: numInput
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: root.pad(fieldBox.modelData.value)
                                color: fieldBox.focused ? Theme.accentLight : Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXl
                                font.weight: Font.DemiBold
                                horizontalAlignment: Text.AlignHCenter
                                validator: IntValidator { bottom: 0; top: fieldBox.modelData.max }
                                selectByMouse: true
                                onEditingFinished: {
                                    const v = root.clamp(parseInt(text || "0", 10), 0, fieldBox.modelData.max)
                                    if (fieldBox.modelData.key === "hh") root.hh = v
                                    else if (fieldBox.modelData.key === "mm") root.mm = v
                                    else root.ss = v
                                    text = root.pad(v)
                                }
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: fieldBox.modelData.label
                                color: fieldBox.focused ? Theme.accentLight : Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                            }
                        }
                    }
                }
            }
        }

        FormSection {
            width: parent.width
            title: qsTr("Options")

            // Toggles — "Start automatically..." / "Show on stage display".
            Repeater {
                model: [
                    { key: "autoStart", label: qsTr("Start automatically when slide goes live") },
                    { key: "showOnStage", label: qsTr("Show on stage display") }
                ]
                delegate: Item {
                    id: toggleRow
                    required property var modelData
                    width: parent.width
                    height: 24

                    Text {
                        anchors.left: parent.left
                        anchors.right: toggleSwitch.left
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: toggleRow.modelData.label
                        elide: Text.ElideRight
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                    }

                    ToggleSwitch {
                        id: toggleSwitch
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 44
                        height: 24
                        checked: toggleRow.modelData.key === "autoStart" ? root.autoStart : root.showOnStage
                        onToggled: {
                            if (toggleRow.modelData.key === "autoStart")
                                root.autoStart = !root.autoStart
                            else
                                root.showOnStage = !root.showOnStage
                        }
                    }
                }
            }
        }
    }
}
