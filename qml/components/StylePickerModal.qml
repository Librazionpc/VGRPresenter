import QtQuick
import VGRPresenterUI

Item {
    id: root
    // Holds no room of its own wherever it is declared: the card lives on the window's overlay.
    visible: false

    property bool open: false

    // What the "New style" card puts in selectedId.
    readonly property string newId: "__new__"

    // The card does Esc = cancel, Enter = Add, and stacks above whatever dialog is already up.
    function accept() {
        if (root.selectedId === root.newId)
            root.newRequested()
        else if (root.selectedId !== "")
            root.applied(root.selectedId)
    }
    onOpenChanged: {
        if (!root.open) {
            card.close()
            return
        }
        // The first style not on the board yet, else a new one: Add always has something to do.
        let first = root.newId
        for (let i = 0; i < StyleListModel.rowCount(); ++i) {
            const style = StyleListModel.getStyle(i)
            if (style.onBoard !== true) {
                first = String(style.id)
                break
            }
        }
        root.selectedId = first
        searchBox.clear()
        root.refilter()
        card.open()
        Qt.callLater(searchBox.forceFocus)
    }

    // ---- Search: a style whose name has the typed words stays; the rest step aside ----
    property string searchQuery: ""
    property int matchCount: 0
    // (the query is passed in, so a binding that calls this follows it)
    function matches(name, query) {
        const q = String(query).trim().toLowerCase()
        return q === "" || String(name).toLowerCase().indexOf(q) >= 0
    }
    function refilter() {
        let n = 0
        for (let i = 0; i < StyleListModel.rowCount(); ++i) {
            if (root.matches(StyleListModel.getStyle(i).name, root.searchQuery))
                ++n
        }
        root.matchCount = n
    }
    onSearchQueryChanged: root.refilter()

    // A handful of distinguishable swatch colors, cycled by index — not
    // meant to represent any real per-style color (none exists yet).
    readonly property var swatchColors: [
        "#6c5ce7", "#3b82f6", "#14b8a6", "#f39c12",
        "#e74c3c", "#8b5cf6", "#2ecc71", "#e84393"
    ]

    function previewColor(value, index) {
        if (typeof value === "string" && value.length > 0 && value !== "transparent")
            return value
        const swatch = root.swatchColors[index % root.swatchColors.length]
        return swatch || Theme.windowBg
    }

    property string selectedId: ""

    // Add was pressed with a style picked (applied), or with "New style" picked (newRequested).
    signal applied(string styleId)
    signal newRequested()
    // The pencil on a style: the caller takes the operator to that style's Edit window.
    signal editRequested(string styleId)
    signal cancelled()

    // One style as a card: its look on top, its name and size under it.
    component StyleCard: Rectangle {
        id: styleTile
        property string title: ""
        property string note: ""
        property string sample: ""
        property color swatch: Theme.windowBg
        property bool selected: false
        // Already on the board: shown, so the list is the whole roster, and not pickable.
        property bool taken: false
        // The pencil in the corner (its hook is "<objectName>_edit").
        property bool editable: false
        signal picked()
        signal editPicked()

        height: 140
        radius: Theme.radiusLg
        color: styleTile.selected ? Qt.alpha(Theme.accent, 0.10)
             : tileHover.hovered && !styleTile.taken ? Theme.hoverBg : Theme.card
        border.width: styleTile.selected ? 2 : 1
        border.color: styleTile.selected ? Theme.accent : Theme.borderSubtle
        Behavior on border.color { ColorAnimation { duration: 100 } }

        Rectangle {
            x: 10
            y: 10
            width: parent.width - 20
            height: 80
            radius: Theme.radiusMd
            opacity: styleTile.taken ? 0.45 : 1
            color: styleTile.swatch
            border.width: 1
            border.color: Theme.borderSubtle

            Text {
                anchors.centerIn: parent
                text: styleTile.sample
                color: Theme.controlInk
                font.family: Theme.fontFamily
                font.pixelSize: 25
                font.weight: Font.DemiBold
            }
        }

        Column {
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 10
            x: 8
            width: parent.width - 16
            spacing: 2
            opacity: styleTile.taken ? 0.45 : 1

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: styleTile.title
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textSm
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: styleTile.note
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textXs
                elide: Text.ElideRight
            }
        }

        HoverHandler { id: tileHover; cursorShape: styleTile.taken ? Qt.ArrowCursor : Qt.PointingHandCursor }
        TapHandler { enabled: !styleTile.taken && !editArea.containsMouse; onTapped: styleTile.picked() }

        // Never dimmed: a style already on the board can still be edited.
        Rectangle {
            objectName: styleTile.objectName === "" ? "" : styleTile.objectName + "_edit"
            visible: styleTile.editable
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: 16
            width: 28
            height: 28
            radius: Theme.radiusMd
            color: editArea.containsMouse ? Theme.accent : Qt.alpha(Theme.windowBg, 0.75)
            border.width: 1
            border.color: Theme.borderSubtle

            IconGlyph {
                anchors.centerIn: parent
                name: "pencil"
                fit: true
                color: Theme.controlInk
                width: 14
                height: 14
            }
            MouseArea {
                id: editArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: styleTile.editPicked()
            }
        }
    }

    ModalCard {
        id: card
        objectName: "selfTestStylePicker"
        title: qsTr("Select style")
        subtitle: qsTr("Choose a style to put on the board, or make a new one.")
        cardWidth: 620
        saveText: qsTr("Add")
        onAccepted: root.accept()
        onCancelled: root.cancelled()

        SearchField {
            id: searchBox
            objectName: "selfTestStylePickerSearch"
            width: parent.width
            height: 36
            placeholder: qsTr("Search styles")
            onEdited: (text) => root.searchQuery = text
            onDismissed: searchBox.clear()
        }

        Text {
            visible: root.searchQuery.trim() !== "" && root.matchCount === 0
            width: parent.width
            text: qsTr("No styles match.")
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textSm
        }

        Grid {
            id: styleGrid
            width: parent.width
            columns: 3
            columnSpacing: 12
            rowSpacing: 12
            readonly property real cardWidth: (width - 24) / 3

            Repeater {
                model: StyleListModel

                delegate: StyleCard {
                    id: styleRow
                    required property int index
                    required property string styleId
                    required property string name
                    required property string res
                    required property string backgroundColor
                    required property bool onBoard

                    objectName: "selfTestStyleCard" + styleRow.index
                    visible: root.matches(styleRow.name, root.searchQuery)
                    editable: true
                    onEditPicked: root.editRequested(styleRow.styleId)
                    width: styleGrid.cardWidth
                    title: styleRow.name
                    note: styleRow.onBoard ? qsTr("On the board") : styleRow.res
                    sample: "Aa"
                    swatch: root.previewColor(styleRow.backgroundColor, styleRow.index)
                    taken: styleRow.onBoard
                    selected: root.selectedId === styleRow.styleId
                    onPicked: root.selectedId = styleRow.styleId
                }
            }

            StyleCard {
                objectName: "selfTestNewStyleCard"
                width: styleGrid.cardWidth
                title: qsTr("New style")
                note: qsTr("Start from scratch")
                sample: "+"
                swatch: Theme.inset
                selected: root.selectedId === root.newId
                onPicked: root.selectedId = root.newId
            }
        }
    }
}
