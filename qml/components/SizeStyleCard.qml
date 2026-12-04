import QtQuick

Column {
    id: root

    // The CanvasItemStyle object(s) being edited. [0] drives what the controls
    // display; any change is applied to every target.
    property list<CanvasItemStyle> targets: []

    readonly property CanvasItemStyle primary: targets.length > 0 ? targets[0] : null
    readonly property bool hasTargets: primary !== null

    property bool fillSupported: true

    // Same reusable undo-notification pattern as TextItemPanel.qml's own
    // undoHook (see its header comment for the full reasoning).
    property var undoHook: null
    property var focusHook: null
    function notifyUndo() {
        if (root.focusHook)
            root.focusHook()
        if (root.undoHook)
            root.undoHook()
    }

    // Fired when the Border row's "Change" chip is clicked — this card owns no
    // colour-picker UI; the consumer reuses its BackgroundColorModal.
    signal changeBorderRequested()
    signal changeBorderStyleRequested()
    readonly property alias borderStyleFieldItem: borderStyleField

    // Shorthands over the primary target so the bindings above stay short.
    readonly property bool borderEnabled: primary ? primary.borderEnabled : false
    readonly property string borderStyle: primary ? primary.borderStyle : "line"
    readonly property string borderStyleLabel: {
        switch (root.borderStyle) {
        case "dotted": return qsTr("Dotted")
        case "dashed": return qsTr("Dashed")
        default: return qsTr("Line")
        }
    }
    readonly property real padding: primary ? primary.padding : 0
    readonly property real cornerRadius: primary ? primary.cornerRadius : 0

    readonly property color boxHue: "#f079b4"
    readonly property color borderHue: "#d8d8d8"

    spacing: 8

    // ---- The box itself ----
    InspectorSection {
        width: parent.width
        title: qsTr("Size & Style")
        icon: "shape"
        iconColor: root.boxHue
        hasChanges: root.hasTargets && (root.padding !== 0 || root.cornerRadius !== 0)
        onResetRequested: {
            root.notifyUndo()
            root.targets.forEach((t) => {
                t.padding = 0
                t.cornerRadius = 0
            })
        }

        Row {
            width: parent.width
            spacing: 12

            NumberField {
                width: (parent.width - 12) / 2
                label: qsTr("Padding")
                value: root.padding
                step: 1
                decimals: 0
                minValue: 0
                maxValue: 64
                enabled: root.hasTargets
                // Same hunt-by-eye case as Opacity (user call: "do the same
                // for padding and corner radius").
                showSlider: true
                onMoved: (v) => {
                    root.notifyUndo()
                    root.targets.forEach((t) => t.padding = v)
                }
            }

            NumberField {
                width: (parent.width - 12) / 2
                label: qsTr("Corner Radius")
                value: root.cornerRadius
                step: 1
                decimals: 0
                minValue: 0
                maxValue: 48
                enabled: root.hasTargets
                showSlider: true
                onMoved: (v) => {
                    root.notifyUndo()
                    root.targets.forEach((t) => t.cornerRadius = v)
                }
            }
        }
    }

    // ---- The stroke ----
    InspectorSection {
        width: parent.width
        title: qsTr("Border")
        icon: "layoutTemplate"
        iconColor: root.borderHue
        // The card-level "this kind of item shows no fill at all" dimming lives
        // on the whole section, so it reads as one greyed group.
        opacity: root.fillSupported ? 1 : 0.4
        Behavior on opacity { NumberAnimation { duration: 100 } }
        hasChanges: root.borderEnabled
        onResetRequested: {
            root.notifyUndo()
            root.targets.forEach((t) => t.borderEnabled = false)
        }

        Item {
            width: parent.width
            height: 30
            enabled: root.fillSupported

            Rectangle {
                id: borderCheckbox
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                height: 20
                width: 20
                radius: 5
                color: root.borderEnabled ? Theme.accent : Theme.inset
                border.color: root.borderEnabled ? Theme.accent : Theme.border
                border.width: 1
                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                Text {
                    anchors.centerIn: parent
                    visible: root.borderEnabled
                    text: "✓"
                    color: Theme.controlInk
                    font.pixelSize: 13
                    font.weight: Font.Bold
                }

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.notifyUndo()
                        root.targets.forEach((t) => t.borderEnabled = !root.borderEnabled)
                    }
                }
            }

            Text {
                anchors.left: borderCheckbox.right
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Show border")
                color: Theme.textPrimary
                font.family: Theme.editFont
                font.pixelSize: 14
                font.weight: Font.Medium

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.notifyUndo()
                        root.targets.forEach((t) => t.borderEnabled = !root.borderEnabled)
                    }
                }
            }

            Rectangle {
                anchors.right: changeChip.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                height: 22
                width: 22
                opacity: root.borderEnabled ? 1 : 0.4
                border.color: Theme.borderSubtle
                border.width: 1
                radius: 5
                Behavior on opacity { NumberAnimation { duration: 100 } }
                color: root.primary ? root.primary.borderColor : Theme.controlInk
            }

            Rectangle {
                id: changeChip
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: 28
                width: 70
                opacity: root.borderEnabled ? 1 : 0.4
                border.color: Theme.border
                border.width: 1
                color: borderChangeArea.containsMouse ? Theme.hoverBg : Theme.inset
                radius: 6
                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }
                Behavior on opacity { NumberAnimation { duration: 100 } }

                Text {
                    anchors.centerIn: parent
                    text: qsTr("Change")
                    color: Theme.textSecondary
                    font.family: Theme.editFont
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: borderChangeArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.changeBorderRequested()
                }
            }
        }

        Row {
            width: parent.width
            spacing: 12

            NumberField {
                width: (parent.width - 12) / 2
                label: qsTr("Width")
                value: root.primary ? root.primary.borderWidth : 2
                step: 1
                decimals: 0
                minValue: 0
                maxValue: 12
                enabled: root.borderEnabled && root.fillSupported
                showSlider: true
                onMoved: (v) => {
                    root.notifyUndo()
                    root.targets.forEach((t) => t.borderWidth = v)
                }
            }

            FieldBox {
                id: borderStyleField
                width: (parent.width - 12) / 2
                enabled: root.borderEnabled && root.fillSupported
                opacity: (root.borderEnabled && root.fillSupported) ? 1 : 0.4
                Behavior on opacity { NumberAnimation { duration: 100 } }
                label: qsTr("Style")
                value: root.borderStyleLabel
                chevron: true
                onTapped: root.changeBorderStyleRequested()
            }
        }
    }
}