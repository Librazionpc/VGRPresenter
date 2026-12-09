import QtQuick
import VGRPresenterUI

// A rounded tile with a glyph in its own colour: what leads a card or a choice.
Rectangle {
    id: root
    property string glyph: ""
    property color tint: Theme.accentLight
    width: 42
    height: 42
    radius: Theme.radiusLg
    color: Qt.alpha(root.tint, 0.14)
    border.width: 1
    border.color: Qt.alpha(root.tint, 0.28)

    IconGlyph {
        anchors.centerIn: parent
        name: root.glyph
        color: root.tint
        fit: true
        width: 19
        height: 19
    }
}
