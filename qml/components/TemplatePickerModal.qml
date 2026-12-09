import QtQuick
import VGRPresenterUI

Item {
    id: root
    // Holds no room of its own wherever it is declared: the card lives on the window's overlay.
    visible: false

    property bool open: false

    // The card does Esc = cancel, Enter = "Use template", and stacks above whatever dialog is already up.
    function accept() { root.applied(root.templateFor(root.selectedKey)) }
    onOpenChanged: {
        if (!root.open) {
            card.close()
            return
        }
        // A fresh look every time: nothing typed, every category, the picked template in view.
        searchBox.clear()
        root.categoryFilter = ""
        card.open()
        Qt.callLater(root.showPicked)
    }
    function showPicked() {
        searchBox.forceFocus()
        for (let i = 0; i < root.filteredTemplates.length; ++i) {
            if (root.filteredTemplates[i].key === root.selectedKey) {
                tileGrid.positionViewAtIndex(i, GridView.Contain)
                return
            }
        }
    }

    // "shows" | "media" | "scripture" — which category this picker is
    // filtering for, set by the consumer right before opening.
    property string contentType: "shows"
    property string contentTypeLabel: "Shows"
    property string selectedKey: "lowerThird"

    property var templates: []

    function nameFor(key) {
        return root.templateFor(key).name
    }
    function templateFor(key) {
        for (let i = 0; i < root.templates.length; ++i) {
            if (root.templates[i].key === key)
                return root.templates[i]
        }
        if (typeof key === "string" && key.length > 0)
            return { key: key, name: legacyPresetNames[key] ?? key }
        return { key: "", name: "" }
    }

    readonly property var legacyPresetNames: ({
        lowerThird: qsTr("Lower Third"),
        title: qsTr("Title"),
        sidebar: qsTr("Sidebar"),
        bottomBar: qsTr("Bottom Bar"),
        fullscreen: qsTr("Fullscreen")
    })

    property var favoriteKeys: ["lowerThird", "sidebar"]
    function isFavorite(key) {
        return root.favoriteKeys.indexOf(key) >= 0
    }
    function toggleFavorite(key) {
        const i = root.favoriteKeys.indexOf(key)
        if (i >= 0) {
            const next = root.favoriteKeys.slice()
            next.splice(i, 1)
            root.favoriteKeys = next
        } else {
            root.favoriteKeys = root.favoriteKeys.concat([key])
        }
    }

    property string searchQuery: ""
    property string categoryFilter: ""
    readonly property var categoryOptions: {
        const seen = {}
        const out = [{ id: "", name: qsTr("All categories") }]
        for (const t of root.templates) {
            if (!t.category || seen[t.category]) continue
            seen[t.category] = true
            out.push({ id: t.category, name: t.categoryName ?? t.category })
        }
        if (out.length > 1) out.sort((a, b) => a.id === "" ? -1 : b.id === "" ? 1 : a.name.localeCompare(b.name))
        return out
    }
    readonly property bool hasCategoryFilter: root.categoryOptions.length > 1
    readonly property string categoryFilterName: {
        for (const c of root.categoryOptions) if (c.id === root.categoryFilter) return c.name
        return qsTr("All categories")
    }

    readonly property var filteredTemplates: root.templates.filter((t) => {
        if (root.categoryFilter !== "" && t.category !== root.categoryFilter)
            return false
        if (root.searchQuery.length > 0 && t.name.toLowerCase().indexOf(root.searchQuery.toLowerCase()) < 0)
            return false
        return true
    })

    // Fired when "Use template" is clicked, carrying the picked template
    // object ({ key, name, description, tag }).
    signal applied(var template)
    // The pencil on a template: the caller takes the operator to that template's Edit screen. Only offered when the
    // host sets `canEdit` (it must have somewhere to take the operator).
    signal editRequested(string key)
    property bool canEdit: false
    signal cancelled()

    // One template as a tile: its look on top, its name and category under it.
    component TemplateTile: Rectangle {
        id: tile
        property string templateKey: ""
        property string title: ""
        property string note: ""
        property color fallbackColor: Theme.accentLight
        property bool selected: false
        property bool favorite: false
        property bool editable: false
        signal picked()
        signal chosen()
        signal editPicked()
        signal starPicked()

        readonly property var design: TemplateLibraryService.design(tile.templateKey)
        readonly property bool hasRealPreview: tile.design.blocks !== undefined && tile.design.blocks.length > 0

        radius: Theme.radiusLg
        color: tile.selected ? Qt.alpha(Theme.accent, 0.10)
             : tileHover.hovered ? Theme.hoverBg : Theme.card
        border.width: tile.selected ? 2 : 1
        border.color: tile.selected ? Theme.accent : Theme.borderSubtle
        Behavior on border.color { ColorAnimation { duration: 100 } }

        Rectangle {
            id: stage
            x: 10
            y: 10
            width: parent.width - 20
            height: Math.round(width * 9 / 16)
            radius: Theme.radiusMd
            color: Theme.windowBg
            border.width: 1
            border.color: Theme.borderSubtle
            clip: true

            DesignPreview {
                anchors.fill: parent
                visible: tile.hasRealPreview
                blocks: tile.hasRealPreview ? tile.design.blocks : []
                background: tile.design.background !== undefined ? tile.design.background : "transparent"
            }
            Text {
                visible: !tile.hasRealPreview
                anchors.centerIn: parent
                text: tile.title
                color: tile.fallbackColor
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textMd
                font.weight: Font.DemiBold
            }
        }

        Column {
            anchors.top: stage.bottom
            anchors.topMargin: 8
            x: 8
            width: parent.width - 16
            spacing: 2

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: tile.title
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textSm
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: tile.note
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textXs
                elide: Text.ElideRight
            }
        }

        HoverHandler { id: tileHover; cursorShape: Qt.PointingHandCursor }
        TapHandler {
            enabled: !editArea.containsMouse && !starArea.containsMouse
            onTapped: tile.picked()
            onDoubleTapped: tile.chosen()
        }

        // The star (top left of the picture) and the pencil (top right), over the picture like the Styles picker's pencil.
        Rectangle {
            anchors.left: stage.left
            anchors.top: stage.top
            anchors.margins: 6
            width: 26
            height: 26
            radius: Theme.radiusMd
            color: starArea.containsMouse ? Theme.hoverBg : Qt.alpha(Theme.windowBg, 0.75)
            border.width: 1
            border.color: Theme.borderSubtle
            Text {
                anchors.centerIn: parent
                text: tile.favorite ? "★" : "☆"
                color: tile.favorite ? Theme.warning : Theme.textSecondary
                font.pixelSize: 14
            }
            MouseArea {
                id: starArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: tile.starPicked()
            }
        }
        Rectangle {
            objectName: tile.objectName === "" ? "" : tile.objectName + "_edit"
            visible: tile.editable
            anchors.right: stage.right
            anchors.top: stage.top
            anchors.margins: 6
            width: 26
            height: 26
            radius: Theme.radiusMd
            color: editArea.containsMouse ? Theme.accent : Qt.alpha(Theme.windowBg, 0.75)
            border.width: 1
            border.color: Theme.borderSubtle

            IconGlyph {
                anchors.centerIn: parent
                name: "pencil"
                fit: true
                color: Theme.controlInk
                width: 13
                height: 13
            }
            MouseArea {
                id: editArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: tile.editPicked()
            }
        }
    }

    ModalCard {
        id: card
        objectName: "selfTestTemplatePicker"
        title: qsTr("Choose template")
        subtitle: qsTr("Templates for %1  ·  %2 available").arg(root.contentTypeLabel.toLowerCase()).arg(root.templates.length)
        cardWidth: 760
        saveText: qsTr("Use template")
        onAccepted: root.accept()
        onCancelled: root.cancelled()

        // ---- Category + search, then the tiles ----
        Row {
            width: parent.width
            spacing: 12

            SelectField {
                visible: root.hasCategoryFilter
                width: 200
                showLabel: false
                value: root.categoryFilterName
                options: root.categoryOptions.map((c) => ({ label: c.name, value: c.id }))
                onValuePicked: (v) => root.categoryFilter = v
            }

            SearchField {
                id: searchBox
                objectName: "selfTestTemplatePickerSearch"
                width: parent.width - (root.hasCategoryFilter ? 212 : 0)
                height: 36
                placeholder: qsTr("Search templates")
                onEdited: (text) => root.searchQuery = text
                onAccepted: if (root.selectedKey !== "") root.accept()
                onDismissed: searchBox.clear()
            }
        }

        Item {
            width: parent.width
            // Two rows and a half: the next row peeks in, so the grid reads as something to scroll.
            height: Math.min(Math.max(1, Math.ceil(root.filteredTemplates.length / 3)) * tileGrid.cellHeight,
                             Math.round(tileGrid.cellHeight * 2.5))

            GridView {
                id: tileGrid
                anchors.fill: parent
                // (the scroll bar floats in the blank strip right of the last column of tiles)
                cellWidth: Math.floor(width / 3)
                cellHeight: Math.round((cellWidth - 12 - 20) * 9 / 16) + 10 + 8 + 38 + 12
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                cacheBuffer: cellHeight
                model: root.filteredTemplates

                delegate: Item {
                    id: cell
                    required property var modelData
                    required property int index
                    width: tileGrid.cellWidth
                    height: tileGrid.cellHeight

                    TemplateTile {
                        objectName: "selfTestTemplateTile" + cell.index
                        x: 0
                        y: 0
                        width: cell.width - 12
                        height: cell.height - 12
                        templateKey: String(cell.modelData.key)
                        title: String(cell.modelData.name)
                        note: String(cell.modelData.categoryName ?? "")
                        fallbackColor: cell.modelData.color || Theme.accentLight
                        selected: root.selectedKey === cell.modelData.key
                        favorite: root.favoriteKeys.indexOf(cell.modelData.key) >= 0
                        editable: root.canEdit
                        onPicked: root.selectedKey = cell.modelData.key
                        onChosen: {
                            root.selectedKey = cell.modelData.key
                            root.accept()
                        }
                        onEditPicked: root.editRequested(String(cell.modelData.key))
                        onStarPicked: root.toggleFavorite(cell.modelData.key)
                    }
                }
            }

            Text {
                visible: root.filteredTemplates.length === 0
                anchors.centerIn: parent
                text: qsTr("No templates match.")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textSm
            }

            AppScrollBar {
                id: gridScrollBar
                flickable: tileGrid
                anchors.right: parent.right
                height: parent.height
            }
        }
    }
}
