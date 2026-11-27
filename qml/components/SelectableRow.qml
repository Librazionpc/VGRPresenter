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

    // ONLY CTRL / SHIFT CLICKS ARE ITS OWN. A handler that accepted every modifier — no modifier included —
    // sat over the whole card and took part in every PLAIN click too, so the card's own buttons stopped
    // answering (Settings · Routing's on/off icon did not switch an output back on). One handler per
    // modifier combination, so a plain click never reaches this layer at all.
    function selectionClick(mods) {
        if (root.selection)
            root.selection.clickWith(root.key, mods, root.orderedKeys ? root.orderedKeys() : [])
    }
    TapHandler {
        acceptedButtons: Qt.LeftButton
        acceptedModifiers: Qt.ControlModifier
        onTapped: root.selectionClick(point.modifiers)
    }
    TapHandler {
        acceptedButtons: Qt.LeftButton
        acceptedModifiers: Qt.ShiftModifier
        onTapped: root.selectionClick(point.modifiers)
    }
    TapHandler {
        acceptedButtons: Qt.LeftButton
        acceptedModifiers: Qt.ControlModifier | Qt.ShiftModifier
        onTapped: root.selectionClick(point.modifiers)
    }
}
