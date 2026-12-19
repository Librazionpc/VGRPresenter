import QtQuick
import VGRPresenterUI
import "../../components"

Item {
    id: root

    // A style another page asked us to edit (Settings · Routing's double-click): its Edit Style window opens as this page
    // appears (or at once when the page is already up), then the host is told it was taken.
    property string openStyleId: ""
    signal openStyleHandled()
    // Edit style was closed, however it was closed.
    signal styleEditorClosed()
    onEditStyleIndexChanged: if (root.editStyleIndex < 0) root.styleEditorClosed()
    // A template's pencil in the template picker: the host closes Settings and opens it on the Edit screen.
    signal templateEditRequested(string id)
    function openRequestedStyle() {
        if (root.openStyleId === "")
            return
        const row = StyleListModel.rowForId(root.openStyleId)
        if (row >= 0)
            root.openEditStyle(row)
        root.openStyleHandled()
    }
    onOpenStyleIdChanged: root.openRequestedStyle()
    Component.onCompleted: root.openRequestedStyle()

    property int modelsRev: 0
    ModelWatch { model: OutputListModel; onTouched: root.modelsRev++ }
    ModelWatch { model: StyleListModel; onTouched: root.modelsRev++ }

    // How many outputs wear the style — by the style's STABLE id (outputs
    // reference styles by id; the old index reference died with reordering).
    function styleUsage(styleId) {
        let count = 0
        const rows = OutputListModel.rowCount()
        for (let i = 0; i < rows; ++i) {
            if (OutputListModel.getOutput(i).styleId === styleId)
                count++
        }
        return count
    }

    readonly property var templateCatalogRev: TemplateLibraryService.totalCount
    function templateNameFor(key) {
        void root.templateCatalogRev
        if (typeof key !== "string" || key === "")
            return qsTr("None")
        if (key.indexOf("tpl-") === 0) {
            const name = TemplateLibraryService.design(key).name
            if (name) return name
        }
        return templatePicker.nameFor(key)
    }
    function templateColorFor(key) {
        void root.templateCatalogRev
        if (typeof key === "string" && key.indexOf("tpl-") === 0) {
            const c = TemplateLibraryService.design(key).color
            if (c) return c
        }
        return ""
    }
    function layoutClassOf(key) { return ScreenHelpers.layoutClassOf(key) }
    property int contextStyleIndex: -1
    property string contextStyleId: ""
    property string contextStyleName: ""
    MenuCatcher {
        menu: styleContextMenu
    }
    DropdownPanel {
        id: styleContextMenu
        z: 50
        visible: false
        model: [
            { label: qsTr("Edit") },
            { label: qsTr("Duplicate") },
            { divider: true },
            { label: qsTr("Delete"), danger: true }
        ]
        onItemActivated: (label) => {
            styleContextMenu.visible = false
            if (root.contextStyleIndex < 0)
                return
            if (label === qsTr("Edit"))
                root.openEditStyle(root.contextStyleIndex)
            else if (label === qsTr("Duplicate"))
                StyleListModel.duplicateStyle(root.contextStyleIndex)
            else if (label === qsTr("Delete"))
                root.requestDeleteStyle(root.contextStyleIndex, root.contextStyleId,
                                        root.contextStyleName)
        }
    }

    property int deleteStyleIndex: -1
    property string deleteStyleName: ""
    property int deleteStyleUsers: 0
    property bool deleteStyleOnAir: false
    function requestDeleteStyle(index, styleId, name) {
        const users = root.styleUsage(styleId)
        if (users === 0) {
            StyleListModel.removeStyle(index)
            return
        }
        root.deleteStyleIndex = index
        root.deleteStyleName = name
        root.deleteStyleUsers = users
        root.deleteStyleOnAir = root.isOnAir(styleId)
        deleteStyleConfirm.open()
    }
    ConfirmDialog {
        id: deleteStyleConfirm
        title: qsTr("Delete “%1”?").arg(root.deleteStyleName)
        message: (root.deleteStyleUsers === 1
                      ? qsTr("1 output uses this style and will be set to None.")
                      : qsTr("%1 outputs use this style and will be set to None.").arg(root.deleteStyleUsers))
                 + (root.deleteStyleOnAir
                        ? "\n" + qsTr("It is ON AIR now — what is on screen will go blank.") : "")
        confirmLabel: qsTr("Delete")
        onConfirmed: {
            if (root.deleteStyleIndex >= 0)
                StyleListModel.removeStyle(root.deleteStyleIndex)
            root.deleteStyleIndex = -1
            deleteStyleConfirm.close()
        }
        onDismissed: {
            root.deleteStyleIndex = -1
            deleteStyleConfirm.close()
        }
    }

    // Is this style ON the active output right now? (engine state, not the
    // roster's opinion — OutputListModel is the one that pushed the spec.)
    function isOnAir(styleId) {
        void root.modelsRev
        if (styleId === "" || !LiveOutputService.live)
            return false
        const rows = OutputListModel.rowCount()
        for (let i = 0; i < rows; ++i) {
            const out = OutputListModel.getOutput(i)
            if (out.styleId === styleId && out.isEnabled !== false)
                return true
        }
        return false
    }

    readonly property var familyInfo: ({
        shows:     { label: qsTr("Shows"),     color: "#9b8ff5", bg: "#2e6c5ce7" },
        media:     { label: qsTr("Media"),     color: "#5eead4", bg: "#2e14b8a6" },
        scripture: { label: qsTr("Scripture"), color: "#fbbf24", bg: "#2ef39c12" },
        table:     { label: qsTr("The Table"), color: "#4ae0b0", bg: "#2e4ae0b0" }
    })
    function familyInfoFor(key) {
        return root.familyInfo[key] ?? { label: String(key), color: Theme.textMuted, bg: Theme.chip }
    }

    // ---- Edit Style dialog ----
    property int editStyleIndex: -1
    property string editStyleName: ""
    property string editStyleContentType: "shows"
    property string editStyleTemplateKey: ""
    property string editStyleBackgroundColor: "transparent"
    property string editStyleBackgroundImage: ""
    property bool editStyleClearOnText: false
    property bool editShowShows: false
    property bool editShowScripture: false
    property bool editShowTable: false
    property string editFamilyShows: ""
    property string editFamilyMedia: ""
    property string editFamilyScripture: ""
    property string editFamilyTable: ""
    property var editShowCategoryTemplates: []
    property string editCategoryTemplateTarget: ""
    // The family the open template picker writes to (openFamilyTemplatePicker sets it).
    property string editTemplateFamily: "shows"
    // The style's own Shows-category label: kept and saved as it was, no longer edited here (it changes no picture).
    property string editStyleCategory: ""
    // The Edit Style dialog's "Different template for some show categories" list: folded unless opened.
    property bool editCategoriesOpen: false

    function openEditStyle(index, family) {
        const data = StyleListModel.getStyle(index)
        root.editStyleIndex = index
        root.editStyleName = data.name
        root.editStyleContentType = data.contentType
        root.editStyleTemplateKey = data.templateKey
        root.editStyleBackgroundColor = data.backgroundColor
        root.editStyleBackgroundImage = data.backgroundImage
        root.editStyleClearOnText = data.clearBackgroundOnText
        root.editShowShows = data.showShows
        root.editShowScripture = data.showScripture
        root.editShowTable = data.showTable
        // A saved pick made for another kind of content is not in use, so the dialog shows it as not picked.
        root.editFamilyShows = TemplateLibraryService.usable(data.familyTemplateShows, "shows")
        root.editFamilyMedia = TemplateLibraryService.usable(data.familyTemplateMedia, "media")
        root.editFamilyScripture = TemplateLibraryService.usable(data.familyTemplateScripture, "scripture")
        root.editFamilyTable = TemplateLibraryService.usable(data.familyTemplateTable, "table")
        root.editShowCategoryTemplates = (data.showCategoryTemplates ?? []).map((entry) => {
            const key = TemplateLibraryService.usable(String(entry.templateKey ?? ""), "shows")
            return { category: String(entry.category ?? ""), templateKey: key,
                     overrideEnabled: key !== "" && !!entry.overrideEnabled }
        })
        const wanted = family || String(data.contentType || "")
        root.editTemplateFamily = (wanted === "shows" || wanted === "scripture"
                                   || wanted === "table") ? wanted : "shows"
        root.editStyleCategory = data.category
    }

    function saveEditStyle() {
        if (root.editStyleIndex < 0)
            return
        StyleListModel.renameStyle(root.editStyleIndex, root.editStyleName)
        StyleListModel.setContentType(root.editStyleIndex, root.editStyleContentType)
        StyleListModel.setTemplateKey(root.editStyleIndex, root.editStyleTemplateKey)
        StyleListModel.setBackgroundColor(root.editStyleIndex, root.editStyleBackgroundColor)
        StyleListModel.setBackgroundImage(root.editStyleIndex, root.editStyleBackgroundImage)
        StyleListModel.setClearBackgroundOnText(root.editStyleIndex, root.editStyleClearOnText)
        StyleListModel.setShowTemplate(root.editStyleIndex, "shows", root.editShowShows)
        StyleListModel.setShowTemplate(root.editStyleIndex, "scripture", root.editShowScripture)
        StyleListModel.setShowTemplate(root.editStyleIndex, "table", root.editShowTable)
        StyleListModel.setFamilyTemplateKey(root.editStyleIndex, "shows", root.editFamilyShows)
        StyleListModel.setFamilyTemplateKey(root.editStyleIndex, "scripture", root.editFamilyScripture)
        StyleListModel.setFamilyTemplateKey(root.editStyleIndex, "table", root.editFamilyTable)
        StyleListModel.setCategory(root.editStyleIndex, root.editStyleCategory)
        StyleListModel.setShowCategoryTemplates(root.editStyleIndex, root.editShowCategoryTemplates)
        root.editStyleIndex = -1
    }

    function showCategoryTemplate(category) {
        return root.editShowCategoryTemplates.find((entry) => String(entry.category) === String(category))
            ?? { category: String(category), templateKey: "", overrideEnabled: false }
    }
    function setShowCategoryTemplate(category, templateKey) {
        const entries = root.editShowCategoryTemplates.filter((entry) => String(entry.category) !== String(category))
        // overrideEnabled is kept only so an older copy of the app reads the same choice: picked = on.
        entries.push({ category: String(category), templateKey: String(templateKey ?? ""),
                       overrideEnabled: String(templateKey ?? "") !== "" })
        root.editShowCategoryTemplates = entries
    }
    // The general template of one content type (the dialog's Templates rows).
    function familyTemplateKeyFor(family) {
        if (family === "shows") return root.editFamilyShows
        if (family === "scripture") return root.editFamilyScripture
        if (family === "table") return root.editFamilyTable
        return root.editFamilyMedia
    }
    function setFamilyTemplateKeyFor(family, key) {
        if (family === "shows") root.editFamilyShows = key
        else if (family === "scripture") root.editFamilyScripture = key
        else if (family === "table") root.editFamilyTable = key
        else root.editFamilyMedia = key
    }
    function openFamilyTemplatePicker(family) {
        root.editCategoryTemplateTarget = ""
        root.editTemplateFamily = family   // (where the picker's pick lands: templatePicker.onApplied)
        const labels = { "shows": qsTr("Shows"), "media": qsTr("Media"), "scripture": qsTr("Scripture"),
                         "table": qsTr("The Table") }
        templatePicker.contentType = family
        templatePicker.contentTypeLabel = labels[family] ?? qsTr("Shows")
        templatePicker.templates = TemplateLibraryService.choices(family)
        templatePicker.selectedKey = root.familyTemplateKeyFor(family)
        templatePicker.open = true
    }

    function openShowCategoryTemplatePicker(category) {
        templatePicker.contentType = "shows"
        templatePicker.contentTypeLabel = qsTr("Shows")
        templatePicker.templates = TemplateLibraryService.choices("shows")
        root.editCategoryTemplateTarget = String(category)
        templatePicker.selectedKey = root.showCategoryTemplate(category).templateKey
        templatePicker.open = true
    }

    function pickBackgroundImage() {
        Qt.callLater(root.applyPickedBackgroundImage)
    }
    function applyPickedBackgroundImage() {
        const path = StyleListModel.pickImageFile()
        if (path !== "")
            root.editStyleBackgroundImage = path
    }

    Flickable {
        id: flick
        objectName: "selfTestStylesFlick"
        anchors.fill: parent
        anchors.rightMargin: Theme.space6 + Theme.space2
        contentWidth: width
        contentHeight: layout.y + layout.height + Theme.space6   // the column's own top offset counts, or the last card sits on the window edge
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: layout
            x: Theme.space6
            y: Theme.space6 * 2 + addStyleBtn.height
            width: flick.width - Theme.space6
            spacing: 16

            // ---- Styles card ----
            Rectangle {
                width: parent.width
                height: stylesCol.height + 28
                radius: Theme.radiusLg
                color: Theme.card
                border.color: Theme.border
                border.width: 1

                Column {
                    id: stylesCol
                    x: 20
                    y: 14
                    width: parent.width - 40
                    spacing: 14

                    Text {
                        visible: (root.modelsRev, StyleListModel.rowCount() === 0)
                        width: parent.width
                        text: qsTr("No styles yet.")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                        topPadding: 4
                    }

                    Repeater {
                        id: stylesRepeater
                        model: StyleListModel

                        delegate: Rectangle {
                            id: styleRow
                            required property int index
                            required property string styleId
                            required property string name
                            required property string res
                            required property string contentType
                            required property string templateKey
                            required property string backgroundColor
                            required property string backgroundImage
                            required property bool showShows
                            required property bool showMedia
                            required property bool showScripture
                            required property bool showTable
                            required property string category
                            readonly property bool isTransparent: styleRow.backgroundColor === "transparent"
                            // The row's content-type chip wears the SHARED
                            // family map (the pills below use the same one).
                            readonly property var contentTypeInfo: root.familyInfoFor(styleRow.contentType)
                            // The four template pills (greyed = off) + image chip,
                            // right on the row — the Edit dialog state at a glance.
                            readonly property bool rowShowShows: showShows
                            readonly property bool rowShowMedia: showMedia
                            readonly property bool rowShowScripture: showScripture
                            readonly property bool rowShowTable: showTable
                            readonly property string rowImage: backgroundImage
                            readonly property string rowCategory: category

                            width: stylesCol.width
                            height: Math.max(64, rowCol.implicitHeight + 16)
                            radius: Theme.radiusMd
                            color: Theme.inset
                            border.width: 1
                            border.color: Theme.borderSubtle

                            Rectangle {
                                id: swatch
                                x: 12
                                anchors.verticalCenter: parent.verticalCenter
                                width: 40
                                height: 40
                                radius: Theme.radiusMd
                                clip: true
                                color: styleRow.isTransparent ? Theme.inset : styleRow.backgroundColor
                                border.color: Theme.borderSubtle
                                border.width: 1

                                Grid {
                                    visible: styleRow.isTransparent && styleRow.rowImage === ""
                                    anchors.fill: parent
                                    columns: 4
                                    rows: 4
                                    Repeater {
                                        model: 16
                                        delegate: Rectangle {
                                            required property int index
                                            width: 10
                                            height: 10
                                            color: (Math.floor(index / 4) + (index % 4)) % 2 === 0 ? "#242633" : Theme.surface
                                        }
                                    }
                                }

                                Image {
                                    visible: styleRow.rowImage !== ""
                                    anchors.fill: parent
                                    source: styleRow.rowImage === "" ? "" : "file:///" + styleRow.rowImage
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                }
                            }

                            Column {
                                id: rowCol
                                anchors.left: swatch.right
                                anchors.leftMargin: 12
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 3

                                TextInput {
                                    width: Math.max(implicitWidth + 2, 120)
                                    text: styleRow.name
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.textSm
                                    font.weight: Font.Medium
                                    selectByMouse: true
                                    onEditingFinished: StyleListModel.renameStyle(styleRow.index, text)
                                }

                                Row {
                                    spacing: 6

                                    Rectangle {
                                        readonly property string layoutClass: {
                                            root.modelsRev
                                            root.templateCatalogRev
                                            const d = StyleListModel.getStyle(styleRow.index)
                                            const keys = [TemplateLibraryService.usable(d.familyTemplateShows, "shows"),
                                                          TemplateLibraryService.usable(d.familyTemplateMedia, "media"),
                                                          TemplateLibraryService.usable(d.familyTemplateScripture, "scripture"),
                                                          TemplateLibraryService.usable(d.familyTemplateTable, "table")]
                                                         .filter(k => k !== "")
                                            if (keys.length === 0)
                                                keys.push(styleRow.templateKey)
                                            const kinds = new Set(keys.map(root.layoutClassOf).filter(c => c !== ""))
                                            return kinds.size === 0 ? "" : kinds.size > 1 ? "mixed" : Array.from(kinds)[0]
                                        }
                                        visible: layoutClass !== ""
                                        anchors.verticalCenter: parent.verticalCenter
                                        height: 18
                                        width: templateLabel.implicitWidth + 12
                                        radius: 4
                                        color: "transparent"
                                        border.width: 1
                                        border.color: Theme.border

                                        Text {
                                            id: templateLabel
                                            anchors.centerIn: parent
                                            text: parent.layoutClass === "lower" ? qsTr("Lower Third")
                                                  : parent.layoutClass === "full" ? qsTr("Full Screen")
                                                  : qsTr("Mixed")
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: 10
                                            font.weight: Font.Bold
                                        }
                                    }

                                    Rectangle {
                                        visible: root.isOnAir(styleRow.styleId)
                                        anchors.verticalCenter: parent.verticalCenter
                                        height: 18
                                        width: onAirLabel.implicitWidth + 12
                                        radius: 9
                                        color: Qt.alpha(Theme.liveBg, 0.2)
                                        border.color: Qt.alpha(Theme.liveBg, 0.4)
                                        border.width: 1

                                        Text {
                                            id: onAirLabel
                                            anchors.centerIn: parent
                                            text: qsTr("● ON AIR")
                                            color: Theme.dangerLight
                                            font.family: Theme.fontFamily
                                            font.pixelSize: 9
                                            font.weight: Font.Bold
                                        }
                                    }

                                    Row {
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: 16

                                        Repeater {
                                            model: {
                                                root.modelsRev
                                                root.templateCatalogRev
                                                const data = StyleListModel.getStyle(styleRow.index)
                                                // The name of the pick in use ("" = none, or one made for something else).
                                                const inUse = (key, family) => {
                                                    const usable = TemplateLibraryService.usable(key, family)
                                                    return usable !== "" ? root.templateNameFor(usable) : ""
                                                }
                                                return [
                                                    { key: "shows", on: styleRow.rowShowShows,
                                                      overrideName: inUse(data.familyTemplateShows, "shows") },
                                                    { key: "media", on: styleRow.rowShowMedia,
                                                      overrideName: inUse(data.familyTemplateMedia, "media") },
                                                    { key: "scripture", on: styleRow.rowShowScripture,
                                                      overrideName: inUse(data.familyTemplateScripture, "scripture") },
                                                    { key: "table", on: styleRow.rowShowTable,
                                                      overrideName: inUse(data.familyTemplateTable, "table") }
                                                ]
                                            }
                                            delegate: Rectangle {
                                                id: familyPill
                                                required property var modelData
                                                readonly property var info: root.familyInfoFor(modelData.key)
                                                readonly property bool overridden: modelData.overrideName !== ""
                                                anchors.verticalCenter: parent.verticalCenter
                                                height: 20
                                                width: pillContent.implicitWidth
                                                radius: 0
                                                color: "transparent"
                                                border.width: 0
                                                opacity: modelData.on ? (pillHover.containsMouse ? 1 : 0.92) : 0.38

                                                Row {
                                                    id: pillContent
                                                    anchors.centerIn: parent
                                                    spacing: 6

                                                    Rectangle {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 7
                                                        height: 7
                                                        radius: 3.5
                                                        color: familyPill.modelData.on ? familyPill.info.color : Theme.textMuted
                                                    }
                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: familyPill.info.label
                                                        color: familyPill.modelData.on ? Theme.textPrimary : Theme.textMuted
                                                        font.family: Theme.fontFamily
                                                        font.pixelSize: 12
                                                        font.weight: Font.Medium
                                                    }
                                                    Text {
                                                        visible: familyPill.overridden
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: Math.min(implicitWidth, 110)
                                                        elide: Text.ElideRight
                                                        text: familyPill.modelData.overrideName
                                                        color: Theme.textMuted
                                                        font.family: Theme.fontFamily
                                                        font.pixelSize: 11
                                                    }
                                                }
                                                MouseArea {
                                                    id: pillHover
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    enabled: familyPill.modelData.on
                                                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                    onClicked: root.openEditStyle(styleRow.index, familyPill.modelData.key)
                                                }
                                            }
                                        }
                                    }

                                    Text {
                                        visible: styleRow.rowCategory !== ""
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "·  " + styleRow.rowCategory
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.italic: true
                                        font.pixelSize: Theme.textXs
                                    }
                                }

                                Row {
                                    spacing: 8

                                    TextInput {
                                        width: Math.max(implicitWidth + 2, 80)
                                        text: styleRow.res
                                        color: Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.textXs
                                        font.weight: Font.Medium
                                        selectByMouse: true
                                        onEditingFinished: StyleListModel.setResolution(styleRow.index, text)
                                    }

                                    Text {
                                        text: {
                                            root.modelsRev
                                            const u = root.styleUsage(styleRow.styleId)
                                            return "·  applied by " + u + (u === 1 ? " output" : " outputs")
                                        }
                                        color: root.isOnAir(styleRow.styleId) ? Theme.dangerLight : Theme.textSecondary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.textXs
                                        font.weight: root.isOnAir(styleRow.styleId) ? Font.DemiBold : Font.Normal
                                    }
                                }
                            }

                            SelectableRow {
                                selection: stylePicks
                                key: styleRow.styleId
                                orderedKeys: () => root.styleKeys()
                            }

                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.RightButton
                                cursorShape: Qt.ArrowCursor
                                onClicked: (mouse) => {
                                    root.contextStyleIndex = styleRow.index
                                    root.contextStyleId = styleRow.styleId
                                    root.contextStyleName = styleRow.name
                                    styleContextMenu.openAt(styleRow, mouse.x, mouse.y, root)
                                }
                            }
                        }
                    }
                }
            }
        }
        MarqueeSelect {
            flickable: flick
            selection: stylePicks
            container: stylesCol
        }
    }

    // ---- MULTI-SELECTION of styles (box drag on blank space, Ctrl+click, Shift+click) ------------------
    SelectionModel { id: stylePicks; name: qsTr("Selected styles") }
    // Every style's id, top to bottom, and the rows of the picked ones (bottom first: removing by row
    // number must not shift the rows still to go).
    function styleKeys() {
        const out = []
        for (let i = 0; i < stylesRepeater.count; ++i) {
            const row = stylesRepeater.itemAt(i)
            if (row) out.push(String(row.styleId))
        }
        return out
    }
    function pickedStyleRows() {
        const rows = []
        for (let i = 0; i < stylesRepeater.count; ++i) {
            const row = stylesRepeater.itemAt(i)
            if (row && stylePicks.isSelected(String(row.styleId)))
                rows.push({ index: i, styleId: String(row.styleId), name: String(row.name) })
        }
        return rows.sort((a, b) => b.index - a.index)
    }
    ModelWatch { model: StyleListModel; onRowsMoved: stylePicks.keepOnly(root.styleKeys()) }
    SelectionBar {
        selection: stylePicks
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 16
        actions: [
            { id: "duplicate", label: qsTr("Duplicate") },
            { id: "delete", label: qsTr("Delete"), danger: true }
        ]
        onTriggered: (id) => {
            const rows = root.pickedStyleRows()
            if (id === "duplicate") {
                for (const r of rows)
                    StyleListModel.duplicateStyle(r.index)
                stylePicks.clear()
            } else if (id === "delete") {
                let users = 0
                let onAir = false
                for (const r of rows) {
                    users += root.styleUsage(r.styleId)
                    onAir = onAir || root.isOnAir(r.styleId)
                }
                bulkStyleConfirm.rows = rows
                bulkStyleConfirm.message = (users > 0
                        ? qsTr("%n output(s) use these styles and will be set to None.", "", users)
                        : qsTr("No output uses them."))
                    + (onAir ? "\n" + qsTr("One is ON AIR now — what is on screen will go blank.") : "")
                bulkStyleConfirm.open()
            }
        }
    }
    ConfirmDialog {
        id: bulkStyleConfirm
        property var rows: []
        title: qsTr("Delete %n style(s)?", "", bulkStyleConfirm.rows.length)
        confirmLabel: qsTr("Delete")
        onConfirmed: {
            for (const r of bulkStyleConfirm.rows)   // bottom first
                StyleListModel.removeStyle(r.index)
            stylePicks.clear()
            bulkStyleConfirm.rows = []
            bulkStyleConfirm.close()
        }
        onDismissed: bulkStyleConfirm.close()
    }

    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Theme.space6 * 2 + addStyleBtn.height
        color: Theme.surface
    }

    Text {
        anchors.left: parent.left
        anchors.leftMargin: Theme.space6
        anchors.verticalCenter: addStyleBtn.verticalCenter
        text: qsTr("Styles")
        color: Theme.textPrimary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.textXl
        font.weight: Font.DemiBold
    }

    Rectangle {
        id: addStyleBtn
        objectName: "selfTestAddStyle"
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: Theme.space6
        anchors.rightMargin: Theme.space6 + Theme.space2
        width: addStyleRow.width + Theme.space6 * 2
        height: 40
        radius: Theme.radiusMd
        color: addStyleArea.pressed ? Qt.darker(Theme.accent, 1.15)
             : addStyleArea.containsMouse ? Qt.lighter(Theme.accent, 1.1)
             : Theme.accent
        Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

        Row {
            id: addStyleRow
            anchors.centerIn: parent
            spacing: 8

            Item {
                width: 11; height: 11
                anchors.verticalCenter: parent.verticalCenter
                Rectangle { anchors.centerIn: parent; width: 11; height: 1.6; radius: 0.8; color: Theme.controlInk }
                Rectangle { anchors.centerIn: parent; width: 1.6; height: 11; radius: 0.8; color: Theme.controlInk }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Add style")
                color: Theme.controlInk
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textSm
                font.weight: Font.DemiBold
            }
        }

        MouseArea {
            id: addStyleArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: StyleListModel.addStyle()
        }
    }

    // Shared app scrollbar at the fixed right edge (sibling of the
    // Flickable — see GeneralScreen's note).
    AppScrollBar {
        x: parent.width - (Theme.space6 + Theme.space2 + width) / 2
        y: Theme.space3
        height: parent.height - Theme.space6
        flickable: flick
    }

    // ---- Edit Style dialog ----
    ModalCard {
        id: editStyleDialog
        objectName: "selfTestEditStyleDialog"
        shown: root.editStyleIndex >= 0
        title: qsTr("Edit style")
        subtitle: qsTr("What this style shows, how it lays it out, and what sits behind it.")
        cardWidth: 600
        saveText: qsTr("Save Changes")
        onCancelled: root.editStyleIndex = -1
        onAccepted: root.saveEditStyle()

        SettingsField {
            width: parent.width
            label: qsTr("Style name")
            text: root.editStyleName
            onTextEdited: (t) => root.editStyleName = t
        }

        // WHAT IT SHOWS: any of the three, each a card that turns on and off.
        Column {
            width: parent.width
            spacing: 8

            SectionLabel { text: qsTr("Content type") }

            Row {
                id: contentTypeRow
                width: parent.width
                spacing: 10

                Repeater {
                    model: [
                        { key: "shows", label: qsTr("Shows"), glyph: "shows", note: qsTr("Songs and shows") },
                        { key: "scripture", label: qsTr("Scripture"), glyph: "bible", note: qsTr("Bible verses") },
                        { key: "table", label: qsTr("The Table"), glyph: "bookOpen", note: qsTr("Sermon text") }
                    ]
                    delegate: ChoiceCard {
                        id: contentCard
                        required property var modelData
                        readonly property bool on: {
                            if (modelData.key === "shows") return root.editShowShows
                            if (modelData.key === "scripture") return root.editShowScripture
                            return root.editShowTable
                        }
                        width: (contentTypeRow.width - contentTypeRow.spacing * 2) / 3
                        glyph: contentCard.modelData.glyph
                        title: contentCard.modelData.label
                        note: contentCard.modelData.note
                        selected: contentCard.on
                        onPicked: {
                            const key = contentCard.modelData.key
                            const next = !contentCard.on
                            if (key === "shows") root.editShowShows = next
                            else if (key === "scripture") root.editShowScripture = next
                            else root.editShowTable = next
                            if (next) {
                                root.editStyleContentType = key
                                root.editTemplateFamily = key
                            } else if (root.editTemplateFamily === key) {
                                const others = ["shows", "scripture", "table"]
                                    .filter((k) => k !== key
                                            && (k === "shows" ? root.editShowShows
                                                : k === "scripture" ? root.editShowScripture
                                                : root.editShowTable))
                                if (others.length > 0)
                                    root.editTemplateFamily = others[0]
                            }
                        }
                    }
                }
            }
        }

        // ---- TEMPLATES: one plain row per kind of content, then (Shows only) the optional per-category ones ----
        // The general template of each content type comes FIRST and is named for what it covers; the category
        // templates sit under Shows, indented, and list only the categories that actually have one — the old
        // dialog listed every library category above the Shows template, and a category's pick read as the
        // general one.
        FormSection {
            width: parent.width
            title: qsTr("Templates")
            // Nothing to choose while no content type is on.
            visible: root.editShowShows || root.editShowScripture || root.editShowTable

            Repeater {
                model: [
                    { key: "shows", label: qsTr("Shows"), hint: qsTr("Every song and show") },
                    { key: "scripture", label: qsTr("Scripture"), hint: qsTr("Bible verses") },
                    { key: "table", label: qsTr("The Table"), hint: qsTr("Sermon paragraphs") }
                ].filter((f) => f.key === "shows" ? root.editShowShows
                              : f.key === "scripture" ? root.editShowScripture : root.editShowTable)
                delegate: Column {
                    id: familyRow
                    required property var modelData
                    readonly property string key: root.familyTemplateKeyFor(modelData.key)
                    width: parent.width
                    spacing: 4

                    Row {
                        spacing: Theme.space2
                        Text {
                            text: familyRow.modelData.label
                            color: Theme.textPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.textSm
                            font.weight: Font.DemiBold
                        }
                        Text {
                            topPadding: 2
                            text: familyRow.modelData.hint
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.textXs
                        }
                    }
                    ValueRow {
                        width: parent.width
                        text: familyRow.key === "" ? qsTr("No template — slides keep their own design")
                                                   : root.templateNameFor(familyRow.key)
                        dim: familyRow.key === ""
                        PillButton {
                            visible: familyRow.key !== ""
                            text: qsTr("Clear")
                            tone: "muted"
                            onClicked: root.setFamilyTemplateKeyFor(familyRow.modelData.key, "")
                        }
                        PillButton {
                            text: familyRow.key === "" ? qsTr("Choose") : qsTr("Change")
                            onClicked: root.openFamilyTemplatePicker(familyRow.modelData.key)
                        }
                    }

                    // ---- Shows only: a different template for some show categories (optional) ----
                    Column {
                        id: categoryBlock
                        visible: familyRow.modelData.key === "shows"
                        width: parent.width - Theme.space4
                        x: Theme.space4
                        topPadding: Theme.space2
                        spacing: 4
                        readonly property var picked: root.editShowCategoryTemplates
                            .filter((e) => String(e.templateKey ?? "") !== "")

                        // THE HEADER FOLDS THE LIST: closed, it still says how many categories have their own template.
                        Item {
                            width: parent.width
                            height: 24
                            Row {
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6
                                IconGlyph {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: root.editCategoriesOpen ? "chevronDown" : "chevronRight"
                                    color: Theme.textPrimary
                                    strokeWidth: 2
                                    width: 12; height: 12
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: qsTr("Different template for some show categories")
                                          + (categoryBlock.picked.length > 0 ? " (" + categoryBlock.picked.length + ")"
                                                                             : qsTr(" (optional)"))
                                    color: categoryHeaderHover.hovered ? Theme.accentLight : Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.textSm
                                    font.weight: Font.DemiBold
                                }
                            }
                            PositionHoverArea {
                                id: categoryHeaderHover
                                anchors.fill: parent
                                onClicked: root.editCategoriesOpen = !root.editCategoriesOpen
                            }
                        }
                        Repeater {
                            model: root.editCategoriesOpen ? categoryBlock.picked : []
                            delegate: ValueRow {
                                required property var modelData
                                width: parent.width
                                text: String(modelData.category) + "  →  " + root.templateNameFor(String(modelData.templateKey))
                                PillButton {
                                    text: qsTr("Remove")
                                    tone: "muted"
                                    onClicked: root.setShowCategoryTemplate(String(modelData.category), "")
                                }
                                PillButton {
                                    text: qsTr("Change")
                                    onClicked: root.openShowCategoryTemplatePicker(String(modelData.category))
                                }
                            }
                        }
                        SelectField {
                            visible: root.editCategoriesOpen
                            width: parent.width
                            showLabel: false
                            placeholder: qsTr("Add a category…")
                            value: ""
                            options: ShowService.libraryCategories
                                .filter((c) => !categoryBlock.picked.some((e) => String(e.category) === String(c)))
                                .map((c) => ({ label: c, value: c }))
                            onValuePicked: (v) => root.openShowCategoryTemplatePicker(v)
                        }
                    }
                }
            }
        }

        FormSection {
            width: parent.width
            title: qsTr("Background")

            FieldCaption { text: qsTr("Colour") }

            ValueRow {
                width: parent.width
                hasSwatch: true
                swatchColor: root.editStyleBackgroundColor === "transparent"
                             ? Theme.inset : root.editStyleBackgroundColor
                text: root.editStyleBackgroundColor === "transparent"
                      ? qsTr("Transparent") : root.editStyleBackgroundColor
                dim: root.editStyleBackgroundColor === "transparent"

                // Seeded with the style's CURRENT background — the palette highlights
                // it instead of a hardcoded default.
                PillButton {
                    text: qsTr("Change")
                    onClicked: styleBgModal.openWith(root.editStyleBackgroundColor)
                }
            }

            Column {
                width: parent.width
                spacing: Theme.space2

                FieldCaption { text: qsTr("Image") }

                ValueRow {
                    width: parent.width
                    hasSwatch: true
                    swatchColor: Theme.card
                    swatchImage: root.editStyleBackgroundImage === ""
                                 ? "" : "file:///" + root.editStyleBackgroundImage
                    text: root.editStyleBackgroundImage === ""
                          ? qsTr("None")
                          : root.editStyleBackgroundImage.split("/").pop()
                    dim: root.editStyleBackgroundImage === ""

                    PillButton {
                        visible: root.editStyleBackgroundImage !== ""
                        text: qsTr("Remove")
                        tone: "muted"
                        onClicked: root.editStyleBackgroundImage = ""
                    }
                    PillButton {
                        text: root.editStyleBackgroundImage === "" ? qsTr("Pick") : qsTr("Change")
                        onClicked: root.pickBackgroundImage()
                    }
                }
            }

            Item {
                width: parent.width
                height: 34

                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Let slides keep their own background")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSm
                }

                ToggleSwitch {
                    id: clearOnTextToggle
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    checked: root.editStyleClearOnText
                    onToggled: root.editStyleClearOnText = !root.editStyleClearOnText
                }
            }
        }
    }

    TemplatePickerModal {
        id: templatePicker
        canEdit: true
        onEditRequested: (key) => {
            templatePicker.open = false
            root.editCategoryTemplateTarget = ""
            root.editStyleIndex = -1     // Edit style gives way too: it stayed over the template editor
            root.templateEditRequested(key)
        }
        onApplied: (tpl) => {
            if (root.editCategoryTemplateTarget !== "") {
                // Picking a category's template IS using it (no separate switch any more).
                root.setShowCategoryTemplate(root.editCategoryTemplateTarget, tpl.key)
                root.editCategoryTemplateTarget = ""
            } else {
                // The pick lands in the PICKED FAMILY's own slot — the only
                // place a general family template choice lives.
                root.setFamilyTemplateKeyFor(root.editTemplateFamily, tpl.key)
            }
            templatePicker.open = false
        }
        onCancelled: templatePicker.open = false
    }

    BackgroundColorModal {
        id: styleBgModal
        title: qsTr("Background Color")
        onApplied: (selection) => {
            root.editStyleBackgroundColor = selection.kind === "color" ? selection.color : selection.from
            styleBgModal.open = false
        }
        onCancelled: styleBgModal.open = false
    }
}