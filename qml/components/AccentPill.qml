import QtQuick
import VGRPresenterUI
import "."

// The app's floating action pill: a glyph and a word on the theme's accent. New show, New variable and the
// passage Search are all this one. The owner places it; it sizes itself.
Rectangle {
    id: root

    property string text: ""
    property string glyph: "plus"   // an IconGlyph name
    readonly property alias hovered: hoverArea.hovered
    signal clicked(var mouse)

    height: 36
    width: row.width + 32
    radius: height / 2
    color: hoverArea.hovered ? Qt.darker(Theme.accent, 1.1) : Theme.accent
    Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

    // the soft shadow of a floating button
    Rectangle { z: -1; anchors.centerIn: parent; anchors.verticalCenterOffset: 3; width: parent.width + 6; height: parent.height + 4; radius: height / 2; color: "#26000000" }
    Rectangle { z: -1; anchors.centerIn: parent; anchors.verticalCenterOffset: 2; width: parent.width + 2; height: parent.height + 2; radius: height / 2; color: "#33000000" }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 8

        PlusGlyph {
            visible: root.glyph === "plus"
            anchors.verticalCenter: parent.verticalCenter
            size: 14
            color: Theme.controlInk
        }
        IconGlyph {
            visible: root.glyph !== "plus"
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: root.glyph === "newShow" ? 1 : 0
            name: root.glyph
            color: Theme.controlInk
            strokeWidth: 2
            width: 15; height: 15
            fit: root.glyph === "search"
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.text
            color: Theme.controlInk
            font.family: Theme.fontFamily
            font.pixelSize: 14
            font.weight: Font.Bold
            textFormat: Text.PlainText
        }
    }

    PositionHoverArea {
        id: hoverArea
        anchors.fill: parent
        onClicked: (mouse) => root.clicked(mouse)
    }
}
