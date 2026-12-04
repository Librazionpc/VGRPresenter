import QtQuick
import VGRPresenterUI

// The app's one search field: the box the Settings bar wears, reused wherever a
// list needs narrowing (Settings sections, the Metadata palette). Its metrics
// live here only, so every host shows the identical control.
Rectangle {
    id: root

    property string placeholder: qsTr("Search")
    // The face of the typed text and the placeholder (a host with its own face asks for it).
    property string uiFamily: Theme.fontFamily
    // The field's text. A host reads it, sets it, or clears it.
    property alias text: searchInput.text
    // The actions catalog's search wears the tab bar's accent rule under the box
    // instead of a focus border; a host that wants that look sets this.
    property bool accentUnderline: false
    readonly property bool editing: searchInput.activeFocus

    signal edited(string text)
    signal accepted()
    signal dismissed()
    signal stepUp()
    signal stepDown()

    // Esc belongs to the host while the box is EMPTY (the Settings card closes
    // on it); a host with its own Esc behaviour sets this so the key is taken
    // even then. With a query, Esc is always the box's own and is consumed.
    property bool escapeTakesEmptyBox: false

    function forceFocus() {
        searchInput.forceActiveFocus()
    }
    function clear() {
        searchInput.text = ""
    }

    implicitWidth: 200
    implicitHeight: 30
    radius: Theme.radiusMd
    color: Theme.inset
    border.width: 1
    border.color: root.accentUnderline ? "transparent"
                                       : (searchInput.activeFocus ? Theme.accent : Theme.border)
    Behavior on border.color { ColorAnimation { duration: 100 } }

    // Clicking the magnifier or the otherwise-empty part of the field should
    // activate typing just like clicking directly on the text.
    MouseArea {
        anchors.fill: parent
        onClicked: searchInput.forceActiveFocus()
    }

    IconGlyph {
        x: 12
        anchors.verticalCenter: parent.verticalCenter
        name: "search"
        color: Theme.textMuted
        width: 12
        height: 12
    }

    TextInput {
        id: searchInput
        anchors.left: parent.left
        anchors.leftMargin: Theme.space6 + Theme.space2
        anchors.right: parent.right
        anchors.rightMargin: Theme.space3
        anchors.verticalCenter: parent.verticalCenter
        font.family: root.uiFamily
        font.pixelSize: Theme.textSm
        color: Theme.textPrimary
        clip: true
        selectByMouse: true

        Text {
            visible: !searchInput.text.length && !searchInput.activeFocus
            text: root.placeholder
            font: searchInput.font
            color: Theme.textMuted
        }

        onTextChanged: root.edited(searchInput.text)

        Keys.onUpPressed: (key) => {
            key.accepted = true
            root.stepUp()
        }
        Keys.onDownPressed: (key) => {
            key.accepted = true
            root.stepDown()
        }
        Keys.onReturnPressed: (key) => {
            key.accepted = true
            root.accepted()
        }
        Keys.onEnterPressed: (key) => {
            key.accepted = true
            root.accepted()
        }
        Keys.onEscapePressed: (key) => {
            if (searchInput.text.length === 0 && !root.escapeTakesEmptyBox)
                return   // the host's key, not this box's
            key.accepted = true
            root.dismissed()
        }
    }

    // The accent rule under the box (see `accentUnderline`). Drawn outside the
    // field's own height so the box keeps the catalog's exact 36 px.
    Rectangle {
        visible: root.accentUnderline
        anchors.left: parent.left
        anchors.right: parent.right
        y: root.height
        height: 2
        radius: 1
        color: Theme.accent
    }
}
