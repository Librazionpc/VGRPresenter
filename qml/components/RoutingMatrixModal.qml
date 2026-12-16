import QtQuick
import VGRPresenterUI
import "."

ModalCard {
    id: root

    property string inputName: ""
    property int channelCount: 1
    property bool autoRoute: false
    property var routes: ({})
    // Consumer-bound revision of BusListModel (modelsRev) — the buses
    // list re-reads through it.
    property int busRev: 0
    // ---- CHANNELS: which of the source's channels feed which side (the mixer's ChannelMatrixFor) ----
    // Bits: 1 = ch1→L, 2 = ch1→R, 4 = ch2→L, 8 = ch2→R; -1 = the default (mono in both ears, stereo straight).
    property int matrix: -1
    // What the source SENDS right now (1 = mono): channel 2's row is shown greyed and inert for a mono source.
    property int sourceChannels: 2
    // The bus Patch section (audio inputs patch each channel to buses; a video source is routed whole).
    property bool showPatch: true
    readonly property int shownMatrix: root.matrix >= 0 ? root.matrix
        : (root.sourceChannels === 1 ? 0x3 : 0x9)
    function toggleMatrix(sourceChannel, side) {
        const bit = 1 << (sourceChannel * 2 + side)
        root.matrix = root.shownMatrix ^ bit
    }

    readonly property var busList: {
        root.busRev
        const arr = []
        for (let i = 0; i < BusListModel.rowCount(); i++) {
            const b = BusListModel.getBus(i)
            arr.push({ name: b.name !== undefined ? b.name : "" })
        }
        return arr
    }

    title: qsTr("%1 — Routing").arg(root.inputName)
    subtitle: qsTr("Choose which buses each channel feeds.")
    cardWidth: 460
    saveText: qsTr("Apply")
    cancelText: qsTr("Discard")

    // { channelIndex: [busIndex, ...] } — the consumer writes this back
    // wherever its state lives (model row or Add-dialog buffer) — and the channel matrix beside it.
    signal applied(bool autoRoute, var routes, int matrix)

    onAccepted: {
        root.applied(root.autoRoute, root.routes, root.matrix)
        root.close()
    }
    onCancelled: root.close()

    FormSection {
        width: parent.width
        title: qsTr("Channels")
        bodySpacing: Theme.space3

        Text {
            width: parent.width
            text: root.sourceChannels === 1
                  ? qsTr("This source sends one channel (mono). Choose which side of the mix it plays on.")
                  : qsTr("Click a cell to send that channel to the side — copy one channel to both, swap, or drop one.")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textXs
            wrapMode: Text.WordWrap
        }

        Row {
            spacing: 18

            Column {
                spacing: 4
                Row {
                    spacing: 4
                    Item { width: 84; height: 22 }
                    Repeater {
                        model: [qsTr("L"), qsTr("R")]
                        delegate: Text {
                            required property string modelData
                            width: 40; height: 22
                            text: modelData
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
                Repeater {
                    model: 2
                    delegate: Row {
                        id: srcRow
                        required property int index
                        // Channel 2 of a mono source does not exist: shown, greyed, inert.
                        readonly property bool absent: srcRow.index >= root.sourceChannels
                        spacing: 4
                        opacity: srcRow.absent ? 0.35 : 1
                        Text {
                            width: 84; height: 34
                            text: qsTr("Channel %1").arg(srcRow.index + 1)
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.textSm
                            verticalAlignment: Text.AlignVCenter
                        }
                        Repeater {
                            model: 2
                            delegate: Rectangle {
                                id: mCell
                                required property int index
                                readonly property bool on: !srcRow.absent
                                    && (root.shownMatrix & (1 << (srcRow.index * 2 + mCell.index))) !== 0
                                objectName: "selfTestChannelMatrix_" + srcRow.index + "_" + mCell.index
                                width: 40; height: 34; radius: 2
                                color: mCell.on ? Theme.info : Theme.inset
                                border.width: 1
                                border.color: Theme.border
                                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }
                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -2
                                    enabled: !srcRow.absent
                                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    onClicked: root.toggleMatrix(srcRow.index, mCell.index)
                                }
                            }
                        }
                    }
                }
            }

            AppButton {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Default")
                variant: "secondary"
                enabled: root.matrix >= 0
                onClicked: root.matrix = -1
            }
        }
    }

    function toggle(channel, bus) {
        if (root.autoRoute) return
        const next = {}
        for (const k in root.routes) next[k] = root.routes[k].slice()
        const list = (next[channel] || []).slice()
        const at = list.indexOf(bus)
        if (at >= 0) list.splice(at, 1)
        else list.push(bus)
        next[channel] = list
        root.routes = next
    }

    FormSection {
        width: parent.width
        visible: root.showPatch
        title: qsTr("Patch")
        bodySpacing: Theme.space4

        // ---- Auto + caption row ------------------------------------
        Item {
            width: parent.width
            height: 34

            Rectangle {
                id: autoBtn
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 74; height: 30; radius: Theme.radiusMd
                color: root.autoRoute ? Theme.accent : Theme.inset
                border.width: 1
                border.color: root.autoRoute ? Theme.accent : Theme.border
                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                Text {
                    anchors.centerIn: parent
                    text: qsTr("Auto")
                    color: root.autoRoute ? Theme.controlInk : Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSm
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.autoRoute = !root.autoRoute
                }
            }

            Text {
                anchors.left: autoBtn.right
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - autoBtn.width - 12
                text: root.autoRoute
                      ? qsTr("Every channel feeds every bus")
                      : qsTr("Click a cell to patch that channel to the bus")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textXs
                elide: Text.ElideRight
            }
        }

        // ---- The matrix ---------------------------------------------
        Flickable {
            id: matrixFlick
            width: parent.width
            height: matrixCol.height
            contentWidth: matrixCol.width
            contentHeight: matrixCol.height
            clip: true
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentWidth > width

            // Vertical wheel scrolls sideways while the matrix overflows.
            WheelHandler {
                enabled: matrixFlick.contentWidth > matrixFlick.width
                onWheel: (event) => {
                    matrixFlick.contentX = Math.max(0, Math.min(
                        matrixFlick.contentWidth - matrixFlick.width,
                        matrixFlick.contentX - event.angleDelta.y))
                }
            }

        Column {
            id: matrixCol
            width: implicitWidth
            spacing: 6

            Row {
                spacing: 6

                Item { width: 46; height: 24 } // row-label gutter

                Row {
                    spacing: 4

                    Repeater {
                        model: root.busList.length

                        delegate: Item {
                            id: colHead
                            required property int index
                            width: 40
                            height: 24

                            Text {
                                anchors.centerIn: parent
                                width: parent.width
                                // The bus list can shrink while the modal is open —
                                // the Repeater may still hand us an index past its end.
                                text: (root.busList[colHead.index] || {}).name || ""
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: 12
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }

            Column {
                spacing: 4

                Repeater {
                    model: root.channelCount

                    delegate: Row {
                        id: chRow
                        required property int index

                        spacing: 6

                        Text {
                            width: 46
                            height: 34
                            text: String(chRow.index + 1)
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.textSm
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }

                        Row {
                            spacing: 4

                            Repeater {
                                model: root.busList.length

                                delegate: Rectangle {
                                    id: cell
                                    required property int index
                                    readonly property int busIndex: cell.index
                                    readonly property bool patched: root.autoRoute
                                        || ((root.routes[chRow.index] || []).indexOf(cell.busIndex) >= 0)
                                    width: 40
                                    height: 34
                                    radius: 2
                                    color: cell.patched ? Theme.info : Theme.inset
                                    border.width: 1
                                    border.color: root.autoRoute ? Theme.borderSubtle : Theme.border
                                    opacity: root.autoRoute ? 0.65 : 1
                                    Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -2   // half the 4 px gap — adjacent hit areas touch, never overlap
                                        cursorShape: root.autoRoute ? Qt.ArrowCursor : Qt.PointingHandCursor
                                        enabled: !root.autoRoute
                                        onClicked: root.toggle(chRow.index, cell.busIndex)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        }

        Item {
            width: parent.width
            height: 10   // the bar's strip under the matrix
            visible: matrixFlick.contentWidth > matrixFlick.width

            AppScrollBar {
                id: matrixBar
                flickable: matrixFlick
                horizontal: true
                anchors.left: parent.left; anchors.right: parent.right
                anchors.leftMargin: 56
                anchors.bottom: parent.bottom
            }
        }

        Text {
            visible: root.busList.length === 0
            width: parent.width
            text: qsTr("No buses yet — add one in Buses & Routing, then patch channels to it here.")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textXs
            wrapMode: Text.WordWrap
        }
    }
}