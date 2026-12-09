import QtQuick
import VGRPresenterUI

// ONE OF A FEW KINDS TO PICK FROM, as a card: glyph, name and a short note. For "what is this?" at the top of a popup;
// a long list of values stays chips or a drop-down. The caller sizes it and says whether it is selected.
Rectangle {
    id: root
    property string glyph: ""
    property color tint: Theme.accentLight
    property string title: ""
    property string note: ""
    property bool selected: false
    // Dimmed and unclickable unless it is the selected one (a kind that can no longer be changed).
    property bool locked: false

    signal picked()

    implicitWidth: 170
    implicitHeight: 62
    radius: Theme.radiusLg
    color: root.selected ? Qt.alpha(root.tint, 0.10) : hover.hovered ? Theme.hoverBg : Theme.card
    border.width: root.selected ? 2 : 1
    border.color: root.selected ? root.tint : Theme.borderSubtle
    enabled: !root.locked
    opacity: !root.locked || root.selected ? 1 : 0.4

    GlyphTile {
        id: tile
        visible: root.glyph !== ""
        x: 12
        anchors.verticalCenter: parent.verticalCenter
        width: root.glyph !== "" ? 36 : 0
        height: 36
        glyph: root.glyph
        tint: root.tint
    }
    Column {
        anchors.left: tile.right
        anchors.leftMargin: root.glyph !== "" ? 10 : 0
        anchors.right: parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 3

        Text {
            width: parent.width
            text: root.title
            elide: Text.ElideRight
            color: Theme.textPrimary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textSm
            font.weight: Font.DemiBold
        }
        Text {
            width: parent.width
            visible: root.note !== ""
            text: root.note
            elide: Text.ElideRight
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textXs
        }
    }

    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
    TapHandler { onTapped: root.picked() }
}
