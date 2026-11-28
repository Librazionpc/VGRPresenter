import QtQuick
import VGRPresenterUI

// Functions — the reference tab's shape, in our own skin: the SHARED library sidebar on the left (the very same
// LibrarySidebar + SidebarRow the Shows list draws its categories with — ground colour, divider, row palette,
// accent bar and all), and the section's page beside it.
//
// VARIABLES is the page built so far: a row per variable with its name, the text it holds and an on/off switch,
// plus a floating New variable pill over the list. The other sections are listed (so the rail
// reads like the reference and each can be filled in on its own) and say so instead of drawing an empty page.
Item {
    id: root

    // Dynamic shows: preview one in the centre page / open one on the Edit canvas.
    signal showRequested(string path, string name, string category)
    signal editRequested(string path)
    // A new show with no file yet, to open on the Edit canvas (New dynamic show).
    signal newShowRequested(string name, string category)

    readonly property var sections: [
        { key: "actions",      label: qsTr("Actions"),      icon: "flag" },
        { key: "timers",       label: qsTr("Timers"),       icon: "timer" },
        { key: "variables",    label: qsTr("Variables"),    icon: "link" },
        { key: "scenes",       label: qsTr("Dynamic shows"), icon: "image" },
        { key: "interactions", label: qsTr("Interactions"), icon: "clickAction" }
    ]
    // THE SECTION YOU WERE ON, kept across restarts ("session.lastFunctionsSection"): the Functions tab reopens where
    // it was left, Variables the first time.
    property string section: "variables"
    property bool sectionRestored: false
    function restoreSection() {
        if (root.sectionRestored || !SettingsService.ready)
            return
        root.sectionRestored = true
        const saved = String(SettingsService.values["session.lastFunctionsSection"] ?? "")
        if (saved !== "" && root.sections.some((s) => s.key === saved))
            root.section = saved
    }
    Component.onCompleted: root.restoreSection()
    Connections {
        target: SettingsService
        enabled: !root.sectionRestored
        function onChanged() { root.restoreSection() }
    }

    function sectionLabel(key) {
        for (const s of root.sections)
            if (s.key === key)
                return s.label
        return key
    }

    // The row the page should focus next (a freshly added variable's value), "" when nothing is pending.
    property string focusVariableId: ""
    function addVariable(kind) {
        const id = FunctionsVariables.add("", kind)
        root.focusVariableId = id
        // A fresh LIST has nothing to type into: open it, so its (empty) entries and the hint show.
        if (kind === "list")
            root.expandedListId = id
    }
    // The list variable whose pushed entries are shown under its row ("" = none).
    property string expandedListId: ""

    Row {
        anchors.fill: parent
        spacing: 0

        // ---- the section rail: the shared sidebar, exactly as the Shows categories use it ----
        LibrarySidebar {
            id: rail

            height: parent.height
            defaultWidth: 320

            Column {
                x: 8
                y: 8
                width: rail.width - 16
                spacing: 2

                Repeater {
                    model: root.sections

                    delegate: SidebarRow {
                        required property var modelData

                        width: parent.width
                        height: 38
                        icon: modelData.icon
                        label: modelData.label
                        selected: root.section === modelData.key
                        onClicked: {
                            root.section = modelData.key
                            // (the operator's own pick is what is remembered — not a section set from code)
                            SettingsService.setValue("session.lastFunctionsSection", String(modelData.key))
                        }
                    }
                }
            }
        }

        // ---- the section's page -----------------------------------------------
        Item {
            id: page
            width: parent.width - rail.width
            height: parent.height

            // ---- Dynamic shows: the list of shows drawn on the Edit canvas ----------------
            DynamicShowsPage {
                id: dynamicShows
                visible: root.section === "scenes"
                anchors.fill: parent
                onShowRequested: (path, name, category) => root.showRequested(path, name, category)
                onEditRequested: (path) => root.editRequested(path)
                onNewShowRequested: (name, category) => root.newShowRequested(name, category)
            }

            // A section with no page of its own says so, in place.
            Text {
                visible: root.section !== "variables" && root.section !== "scenes"
                anchors.centerIn: parent
                width: Math.min(parent.width - 40, 420)
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: qsTr("%1 has no page yet — Variables is the one built so far.")
                          .arg(root.sectionLabel(root.section))
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textSm
            }

            // ---- Variables -----------------------------------------------------
            Flickable {
                id: varsFlick
                visible: root.section === "variables"
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                anchors.topMargin: 16
                bottomMargin: 70       // keep the last row clear of the floating button
                clip: true
                contentHeight: varsCol.height
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: varsCol
                    width: varsFlick.width - 12     // the scrollbar's gutter

                    Text {
                        visible: FunctionsVariables.count === 0
                        y: 24
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: qsTr("No variables yet — New variable adds one.")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                    }

                    Repeater {
                        model: FunctionsVariables.items

                        delegate: Item {
                            id: varRow
                            required property var modelData

                            readonly property int gap: 12
                            readonly property real nameW: Math.round(varRow.width * 0.28)
                            readonly property real valueW: Math.max(120, varRow.width - varRow.nameW - 132)

                            readonly property bool isList: modelData.kind === "list"
                            readonly property bool expanded: varRow.isList && root.expandedListId === modelData.id
                            // The list's pushed entries (re-read whenever the store moves).
                            readonly property var listEntries: {
                                void ListVariableService.revision
                                return varRow.isList ? ListVariableService.entries(String(modelData.id)) : []
                            }
                            readonly property int entryRowH: 34
                            readonly property real detailH: varRow.expanded
                                ? 30 + Math.max(1, varRow.listEntries.length) * varRow.entryRowH + 10 : 0

                            width: varsCol.width
                            height: 56 + varRow.detailH

                            HoverHandler { id: varHover }

                            // MULTI-SELECTION: the box (MarqueeSelect) finds the row by this key; Ctrl / Shift +
                            // click on the row (anywhere but its fields) adds it / a range.
                            readonly property string selectionKey: String(modelData.id)
                            readonly property bool picked: { Deps.on(varPicks.map); return varPicks.isSelected(varRow.selectionKey) }
                            Rectangle {
                                anchors.fill: parent
                                anchors.leftMargin: -6
                                anchors.rightMargin: -6
                                z: -1
                                visible: varRow.picked
                                radius: 6
                                color: Qt.alpha(Theme.accent, 0.14)
                                border.width: 1
                                border.color: Qt.alpha(Theme.accent, 0.6)
                            }
                            TapHandler {
                                acceptedButtons: Qt.LeftButton
                                acceptedModifiers: Qt.KeyboardModifierMask
                                onTapped: (eventPoint) => {
                                    const mods = point.modifiers
                                    if (mods & (Qt.ControlModifier | Qt.ShiftModifier))
                                        varPicks.clickWith(varRow.selectionKey, mods,
                                                           FunctionsVariables.items.map((v) => String(v.id)))
                                }
                            }

                            Row {
                                id: headRow
                                anchors.top: parent.top
                                width: parent.width
                                height: 56
                                spacing: varRow.gap

                                IconGlyph {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: varRow.isList ? "clock" : "link"
                                    color: Theme.accent
                                    width: 16; height: 16
                                    fit: true
                                }

                                // The name is the row's editable title — click it and type, like any other field.
                                TextInput {
                                    id: nameInput
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: varRow.nameW
                                    text: varRow.modelData.name
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 14
                                    font.weight: Font.Medium
                                    selectByMouse: true
                                    clip: true
                                    onEditingFinished: FunctionsVariables.setName(varRow.modelData.id, text)
                                    Keys.onEscapePressed: focus = false
                                }

                                // The value: what the variable holds right now.
                                Rectangle {
                                    id: valueBox
                                    visible: !varRow.isList
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: varRow.valueW
                                    height: 40
                                    radius: 8
                                    color: Theme.inset
                                    border.width: 1
                                    border.color: valueInput.activeFocus ? Theme.accent : Theme.borderSubtle
                                    Behavior on border.color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                                    Text {
                                        visible: valueInput.text === ""
                                        anchors.left: parent.left
                                        anchors.leftMargin: 12
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: qsTr("Value")
                                        color: Theme.textMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 14
                                    }

                                    TextInput {
                                        id: valueInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 12
                                        verticalAlignment: TextInput.AlignVCenter
                                        text: varRow.modelData.text
                                        color: Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 14
                                        selectByMouse: true
                                        clip: true
                                        onTextEdited: FunctionsVariables.setText(varRow.modelData.id, text)
                                        Keys.onEscapePressed: focus = false

                                        // A brand-new variable starts ready to type into.
                                        Component.onCompleted: if (root.focusVariableId === varRow.modelData.id)
                                                                   forceActiveFocus()
                                    }
                                }

                                // A LIST variable shows what it holds instead of a text box: "5 entries · 4 on",
                                // and a click opens the entries under the row.
                                Rectangle {
                                    id: listBox
                                    visible: varRow.isList
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: varRow.valueW
                                    height: 40
                                    radius: 8
                                    color: Theme.inset
                                    border.width: 1
                                    border.color: Theme.borderSubtle

                                    HoverGlow { anchors.fill: parent; radius: 8; hovered: listHover.hovered; glowColor: Theme.hoverBg }
                                    Text {
                                        anchors.left: parent.left
                                        anchors.leftMargin: 12
                                        anchors.right: chevron.left
                                        anchors.rightMargin: 8
                                        anchors.verticalCenter: parent.verticalCenter
                                        elide: Text.ElideRight
                                        text: {
                                            const n = varRow.listEntries.length
                                            if (n === 0)
                                                return qsTr("Empty — push History into it")
                                            let on = 0
                                            for (const e of varRow.listEntries)
                                                if (e.on !== false)
                                                    ++on
                                            return qsTr("%1 entries · %2 on").arg(n).arg(on)
                                        }
                                        color: varRow.listEntries.length === 0 ? Theme.textMuted : Theme.textPrimary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 14
                                    }
                                    Text {
                                        id: chevron
                                        anchors.right: parent.right
                                        anchors.rightMargin: 12
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "\u25BE"
                                        rotation: varRow.expanded ? 180 : 0
                                        color: Theme.textMuted
                                        font.pixelSize: 14
                                        Behavior on rotation { NumberAnimation { duration: Theme.hoverFade } }
                                    }
                                    PositionHoverArea {
                                        id: listHover
                                        anchors.fill: parent
                                        checkAncestors: false
                                        showCursor: true
                                        onClicked: root.expandedListId = varRow.expanded ? "" : String(varRow.modelData.id)
                                    }
                                }

                                ToggleSwitch {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 44
                                    height: 24
                                    checked: varRow.modelData.enabled
                                    onToggled: FunctionsVariables.setEnabled(varRow.modelData.id, !varRow.modelData.enabled)
                                }

                                // Removing is a hover action — the page itself stays as calm as the reference.
                                Item {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 24; height: 24
                                    opacity: varHover.hovered ? 1 : 0
                                    Behavior on opacity { NumberAnimation { duration: Theme.hoverFade } }

                                    IconGlyph {
                                        anchors.centerIn: parent
                                        name: "trash"
                                        color: removeHover.containsMouse ? Theme.dangerLight : Theme.textMuted
                                        width: 14; height: 14
                                        fit: true
                                    }
                                    MouseArea {
                                        id: removeHover
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        enabled: varHover.hovered
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: FunctionsVariables.remove(varRow.modelData.id)
                                    }
                                }
                            }

                            // ---- the list's entries, under its row ----
                            Item {
                                id: detail
                                visible: varRow.expanded
                                anchors.top: headRow.bottom
                                anchors.left: parent.left
                                anchors.leftMargin: 28
                                anchors.right: parent.right
                                height: varRow.detailH

                                Row {
                                    id: listActions
                                    anchors.top: parent.top
                                    height: 30
                                    spacing: 8
                                    Repeater {
                                        model: [
                                            { id: "on",    label: qsTr("All on") },
                                            { id: "off",   label: qsTr("All off") },
                                            { id: "clear", label: qsTr("Clear") }
                                        ]
                                        delegate: Item {
                                            required property var modelData
                                            width: actionText.width + 16
                                            height: 26
                                            anchors.verticalCenter: parent.verticalCenter
                                            enabled: varRow.listEntries.length > 0
                                            opacity: enabled ? 1 : 0.4
                                            HoverGlow { anchors.fill: parent; radius: 6; hovered: actionHover.hovered; glowColor: Theme.hoverBg }
                                            Text {
                                                id: actionText
                                                anchors.centerIn: parent
                                                text: modelData.label
                                                color: Theme.textSecondary
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.textSm
                                            }
                                            PositionHoverArea {
                                                id: actionHover
                                                anchors.fill: parent
                                                checkAncestors: false
                                                showCursor: true
                                                onClicked: {
                                                    const id = String(varRow.modelData.id)
                                                    if (modelData.id === "on") ListVariableService.setAllOn(id, true)
                                                    else if (modelData.id === "off") ListVariableService.setAllOn(id, false)
                                                    else ListVariableService.clear(id)
                                                }
                                            }
                                        }
                                    }
                                }

                                Text {
                                    visible: varRow.listEntries.length === 0
                                    anchors.top: listActions.bottom
                                    anchors.left: parent.left
                                    anchors.leftMargin: 8
                                    height: varRow.entryRowH
                                    verticalAlignment: Text.AlignVCenter
                                    text: qsTr("Nothing pushed yet — right-click a row in History (The Table or Scripture) and choose Push to this list.")
                                    color: Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.textSm
                                }

                                Column {
                                    anchors.top: listActions.bottom
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    Repeater {
                                        model: varRow.listEntries
                                        delegate: Item {
                                            id: entryRow
                                            required property var modelData
                                            readonly property bool on: modelData.on !== false
                                            width: parent.width
                                            height: varRow.entryRowH

                                            HoverHandler { id: entryHover }

                                            ToggleSwitch {
                                                id: entrySwitch
                                                anchors.left: parent.left
                                                anchors.leftMargin: 8
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 36
                                                height: 20
                                                checked: entryRow.on
                                                onToggled: ListVariableService.setEntryOn(String(varRow.modelData.id),
                                                                                          String(entryRow.modelData.eid), !entryRow.on)
                                            }
                                            Text {
                                                anchors.left: entrySwitch.right
                                                anchors.leftMargin: 12
                                                anchors.right: entryRemove.left
                                                anchors.rightMargin: 8
                                                anchors.verticalCenter: parent.verticalCenter
                                                elide: Text.ElideRight
                                                // exactly what a slide draws for this entry
                                                text: ListVariableService.lineFor(entryRow.modelData)
                                                color: entryRow.on ? Theme.textPrimary : Theme.textMuted
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.textSm
                                                font.strikeout: !entryRow.on
                                            }
                                            Item {
                                                id: entryRemove
                                                anchors.right: parent.right
                                                anchors.rightMargin: 4
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 24; height: 24
                                                opacity: entryHover.hovered ? 1 : 0
                                                Behavior on opacity { NumberAnimation { duration: Theme.hoverFade } }
                                                IconGlyph {
                                                    anchors.centerIn: parent
                                                    name: "trash"
                                                    color: entryRemoveHover.containsMouse ? Theme.dangerLight : Theme.textMuted
                                                    width: 13; height: 13
                                                    fit: true
                                                }
                                                MouseArea {
                                                    id: entryRemoveHover
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    enabled: entryHover.hovered
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: ListVariableService.removeEntry(String(varRow.modelData.id),
                                                                                               String(entryRow.modelData.eid))
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: 1
                                color: Theme.borderSubtle
                            }
                        }
                    }

                }
                MarqueeSelect {
                    flickable: varsFlick
                    selection: varPicks
                    container: varsCol
                }
            }
            SelectionBar {
                visible: root.section === "variables" && varPicks.count > 0
                selection: varPicks
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 16
                actions: [
                    { id: "on", label: qsTr("Turn on") },
                    { id: "off", label: qsTr("Turn off") },
                    { id: "delete", label: qsTr("Delete"), danger: true }
                ]
                onTriggered: (id) => {
                    const ids = varPicks.keys.slice()
                    if (id === "on" || id === "off") {
                        for (const v of FunctionsVariables.items)
                            if (ids.indexOf(String(v.id)) >= 0 && (v.enabled !== false) !== (id === "on"))
                                FunctionsVariables.setEnabled(v.id, id === "on")
                    } else if (id === "delete") {
                        varDeleteConfirm.ids = ids
                        varDeleteConfirm.open()
                    }
                }
            }

            AppScrollBar {
                visible: root.section === "variables"
                anchors.right: parent.right
                anchors.rightMargin: 4
                anchors.top: varsFlick.top
                width: 8
                height: varsFlick.height
                flickable: varsFlick
            }
        }
    }

    // ---- MULTI-SELECTION of variables (box drag on blank space, Ctrl+click, Shift+click) ---------------
    SelectionModel { id: varPicks; name: qsTr("Selected variables") }
    Connections {
        target: FunctionsVariables
        function onItemsChanged() { varPicks.keepOnly(FunctionsVariables.items.map((v) => String(v.id))) }
    }
    onSectionChanged: varPicks.clear()
    ConfirmDialog {
        id: varDeleteConfirm
        property var ids: []
        title: qsTr("Delete %n variable(s)?", "", varDeleteConfirm.ids.length)
        message: qsTr("A slide that shows one of them will show nothing in its place.")
        confirmLabel: qsTr("Delete")
        onConfirmed: {
            for (const id of varDeleteConfirm.ids)
                FunctionsVariables.remove(id)
            varPicks.clear()
            varDeleteConfirm.ids = []
            varDeleteConfirm.close()
        }
        onDismissed: varDeleteConfirm.close()
    }

    // Floating add action, like New show and New overlay. The list scrolls underneath it.
    Rectangle {
        id: newBtn
        // ONE floating add button for the sections that add things: New variable, New dynamic show.
        visible: root.section === "variables" || root.section === "scenes"
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: 22
        anchors.bottomMargin: 16
        height: 36
        width: newRow.width + 32
        radius: 18
        color: newArea.containsMouse ? Qt.lighter(Theme.accent, 1.08) : Theme.accent
        Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

        Rectangle { anchors.centerIn: parent; anchors.verticalCenterOffset: 3; width: parent.width + 6; height: parent.height + 4; radius: 20; color: "#26000000" }
        Rectangle { anchors.centerIn: parent; anchors.verticalCenterOffset: 2; width: parent.width + 2; height: parent.height + 2; radius: 19; color: "#33000000" }

        Row {
            id: newRow
            anchors.centerIn: parent
            spacing: 8

            PlusGlyph {
                anchors.verticalCenter: parent.verticalCenter
                size: 14
                color: Theme.controlInk
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.section === "scenes" ? qsTr("New dynamic show") : qsTr("New variable")
                color: Theme.controlInk
                font.family: Theme.fontFamily
                font.pixelSize: 14
                font.weight: Font.Bold
            }
        }

        MouseArea {
            id: newArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: (mouse) => {
                if (root.section === "scenes") {
                    dynamicShows.createShow()
                    return
                }
                newMenu.openAt(newBtn, mouse.x, mouse.y, root)
            }
        }
    }

    // New variable: a text variable (you type its words) or a LIST variable (filled by pushing History).
    MenuCatcher { menu: newMenu }
    DropdownPanel {
        id: newMenu
        z: 50
        visible: false
        fitContentWidth: true
        model: [
            { id: "text", label: qsTr("New text variable") },
            { id: "list", label: qsTr("New list variable") }
        ]
        onItemActivated: (label, item) => {
            newMenu.visible = false
            root.addVariable(item && item.id === "list" ? "list" : "text")
        }
    }
}
