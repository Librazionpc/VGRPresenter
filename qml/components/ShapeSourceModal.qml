import QtQuick
import VGRPresenterUI

Item {
    id: root
    // Holds no room of its own wherever it is declared: the card lives on the window's overlay.
    visible: false

    property bool open: false

    // The card does Esc = cancel, Enter = Add, and stacks above whatever dialog is already up.
    function accept() { root.applied({ shapeType: root.selectedType }) }
    onOpenChanged: root.open ? card.open() : card.close()

    property var shapeTypes: [
        { key: "rectangle", label: qsTr("Rectangle") },
        { key: "circle", label: qsTr("Circle") },
        { key: "line", label: qsTr("Line") },
        { key: "triangle", label: qsTr("Triangle") },
        { key: "arrow", label: qsTr("Arrow") },
        { key: "star", label: qsTr("Star") },
        { key: "rounded", label: qsTr("Rounded") },
        { key: "hexagon", label: qsTr("Hexagon") }
    ]
    readonly property var glyphs: ({
        rectangle: "▭", circle: "●", line: "—", triangle: "▲",
        arrow: "→", star: "★", rounded: "▢", hexagon: "⬡"
    })

    property string selectedType: "rectangle"

    // { shapeType } — the consumer decides what a "shape" canvas item does
    // with it (see EditScreen.qml's shapeContent).
    signal applied(var config)
    signal cancelled()

    ModalCard {
        id: card
        objectName: "selfTestShapeModal"
        title: qsTr("Add shape")
        subtitle: qsTr("Choose a shape to add to this slide.")
        cardWidth: 520
        saveText: qsTr("Add Shape")
        onAccepted: root.accept()
        onCancelled: root.cancelled()

        Grid {
            id: shapeGrid
            width: parent.width
            columns: 4
            columnSpacing: 12
            rowSpacing: 12

            Repeater {
                model: root.shapeTypes
                delegate: Rectangle {
                    id: shapeCell
                    required property var modelData
                    readonly property bool selected: root.selectedType === shapeCell.modelData.key

                    width: (shapeGrid.width - 36) / 4
                    height: 90
                    radius: Theme.radiusLg
                    color: shapeCell.selected ? Qt.alpha(Theme.accent, 0.10) : (cellArea.containsMouse ? Theme.hoverBg : Theme.card)
                    border.color: shapeCell.selected ? Theme.accent : Theme.borderSubtle
                    border.width: shapeCell.selected ? 2 : 1
                    Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                    Text {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: -10
                        text: root.glyphs[shapeCell.modelData.key]
                        color: shapeCell.selected ? Theme.accentLight : Theme.textMuted
                        font.pixelSize: 30
                    }

                    Text {
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 10
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: shapeCell.modelData.label
                        // Selected cell's label is the brightest; an unselected one takes
                        // the second-level tone — the same pairing SelectableChip uses.
                        color: shapeCell.selected ? Theme.textPrimary : Theme.textSecondary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                    }

                    MouseArea {
                        id: cellArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.selectedType = shapeCell.modelData.key
                    }
                }
            }
        }
    }
}
