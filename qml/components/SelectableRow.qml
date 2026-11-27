import QtQuick
import VGRPresenterUI

// MAKES ONE ROW (or card) PART OF A MULTI-SELECTION. Drop it inside the row: it fills the row, draws the
// selected ring over it, takes Ctrl / Shift + click on the row (a plain click still reaches the row's own
// controls — this only listens), and carries the row's `selectionKey`, which is how MarqueeSelect (the box
// drag, in children mode) finds the row.
//
//   SelectableRow { selection: stylePicks; key: styleRow.styleId; orderedKeys: () => root.styleKeys() }
Item {
    id: root

    // (null = not part of a selection: nothing drawn, nothing taken.)
    property SelectionModel selection: null
    required property string key
    // Every key of the list, top to bottom (for Shift+click's range): a function, read only when needed.
    property var orderedKeys: null
    property real radius: Theme.radiusMd

    anchors.fill: parent
    z: 5
    visible: root.selection !== null

    // (MarqueeSelect reads this.)
    readonly property string selectionKey: root.selection ? root.key : ""
    readonly property bool picked: {
        if (!root.selection)
            return false
        void root.selection.map
        return root.selection.isSelected(root.key)
    }

    Rectangle {
        anchors.fill: parent
        visible: root.picked
        radius: root.radius
        color: Qt.alpha(Theme.accent, 0.12)
        border.width: 2
        border.color: Theme.accent
    }

    TapHandler {
        acceptedButtons: Qt.LeftButton
        acceptedModifiers: Qt.KeyboardModifierMask
        onTapped: {
            const mods = point.modifiers
            if (mods & (Qt.ControlModifier | Qt.ShiftModifier))
                root.selection.clickWith(root.key, mods, root.orderedKeys ? root.orderedKeys() : [])
        }
    }
}
