import QtQuick
import VGRPresenterUI

// DYNAMIC SHOWS (Functions · Dynamic shows): shows that are drawn entirely on the Edit canvas and go
// on air exactly as drawn — no template lays them out, no auto-fit resizes their text, so a variable
// block (the on-air list, a timer, anything) stays where it was placed.
//
// They are ordinary shows kept in their own library category ("Dynamic shows"), so saving, editing,
// duplicating and deleting are the Shows library's own, and the Show centre recognises the category
// and skips templating (ShowCenter.isDynamic). This page is the LIST of them, like the Shows list: one row
// per show. A single click shows it on the Show page — as it plays, an item's Max lines / Max words split
// included; a double-click also adds it to the open project; right-click for its menu (Edit is there).
Item {
    id: root

    // The library category every dynamic show lives in (ShowCenter reads the same name).
    readonly property string category: "Dynamic shows"

    signal showRequested(string path, string name, string category)   // preview it in the centre page
    signal editRequested(string path)                                 // open it on the Edit canvas

    // The shows in the category, re-read whenever the library changes.
    readonly property var items: {
        Deps.on(ShowService.libraryShows)
        return ShowService.libraryShowsIn(root.category)
    }
    property string selectedPath: ""
    property var menuItem: null   // the show the right-click menu was opened on

    // A new dynamic show opens on the Edit canvas WITHOUT a file: an empty show is not written. It is filed in
    // "Dynamic shows" the first time it has something on it (autosave, or before another show replaces it —
    // ShowSession.newShow / saveQuietly).
    signal newShowRequested(string name, string category)
    function createShow() {
        root.newShowRequested(qsTr("Untitled dynamic show"), root.category)
    }

    // ---- the list (the Shows list's own rows: the mark, the name, the day it changed) ------------------------
    ListView {
        id: flick
        objectName: "selfTestDynamicShowsList"
        anchors.fill: parent
        anchors.margins: 8
        anchors.bottomMargin: 8
        clip: true
        spacing: 0
        boundsBehavior: Flickable.StopAtBounds
        model: root.items

        delegate: Rectangle {
            id: card
            required property var modelData
            required property int index
            readonly property string path: String(modelData.path)
            readonly property bool picked: { Deps.on(showPicks.map); return showPicks.isSelected(card.path) }
            readonly property bool selected: root.selectedPath === card.path

            width: ListView.view.width - 8
            height: 32
            radius: 4
            color: card.picked ? Qt.alpha(Theme.accent, 0.20)
                 : card.selected ? Theme.activeBg : ListRows.stripeOverlay(index)
            Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

            HoverGlow {
                anchors.fill: parent
                radius: parent.radius
                hovered: cardHover.hovered
                glowColor: Theme.hoverBg
            }
            IconGlyph {
                x: 8
                anchors.verticalCenter: parent.verticalCenter
                name: "shows"
                color: cardHover.hovered || card.selected ? Theme.accent : Theme.textMuted
                width: 15; height: 15
                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }
            }
            Text {
                x: 31
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - x - dateLabel.width - 28
                elide: Text.ElideRight
                text: String(card.modelData.name ?? "") !== "" ? String(card.modelData.name) : qsTr("Unnamed")
                font.italic: String(card.modelData.name ?? "") === ""
                color: Theme.textPrimary
                font.family: Theme.fontFamily
                font.pixelSize: 14
                textFormat: Text.PlainText
            }
            Text {
                id: dateLabel
                anchors.right: parent.right
                anchors.rightMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                width: 201
                horizontalAlignment: Text.AlignRight
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: 13
                text: {
                    Deps.on(SettingsService.localeRevision)
                    const ms = Number(card.modelData.modifiedMs ?? 0)
                    return ms > 0 ? Qt.formatDate(new Date(ms), "dddd d, MMMM yyyy") : ""
                }
                textFormat: Text.PlainText
            }

            PositionHoverArea {
                id: cardHover
                anchors.fill: parent
                checkAncestors: false
                showCursor: true
                onClicked: (mouse) => {
                    // Ctrl / Shift: a multi-select click, nothing else.
                    if (showPicks.clickWith(card.path, mouse ? mouse.modifiers : 0,
                                            root.items.map((s) => String(s.path))))
                        return
                    // A single click: the show on the Show page, as it plays (an item's Max lines / Max words
                    // split into its parts there).
                    root.selectedPath = card.path
                    root.showRequested(card.path, String(card.modelData.name ?? ""), root.category)
                }
                // Double-click: as in the Shows list — into the open project, and on the Show page. (Editing is the
                // right-click menu's Edit: a double-click in a service must not drop you into the editor.)
                onDoubleClicked: (mouse) => {
                    if (mouse && (mouse.modifiers & (Qt.ControlModifier | Qt.ShiftModifier)))
                        return
                    const name = String(card.modelData.name ?? "")
                    root.selectedPath = card.path
                    ProjectService.dropOnProject("show_drawer", [{ ref: card.path, name: name }])
                    root.showRequested(card.path, name, root.category)
                }
            }
            // Right-click: the app's drop-down menu.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton
                cursorShape: Qt.ArrowCursor
                onClicked: (mouse) => {
                    root.selectedPath = card.path
                    root.menuItem = card.modelData
                    cardMenu.openAt(card, mouse.x, mouse.y, root)
                }
            }
        }
        MarqueeSelect {
            flickable: flick
            selection: showPicks
            count: flick.count
            keyAt: (i) => String(root.items[i].path)
            rowHeight: 32
        }
    }

    // ---- MULTI-SELECTION (box drag on blank space, Ctrl+click, Shift+click) --------------------------
    SelectionModel { id: showPicks; name: qsTr("Selected dynamic shows") }
    onItemsChanged: showPicks.keepOnly(root.items.map((s) => String(s.path)))
    function pickedShows() { return root.items.filter((s) => showPicks.isSelected(String(s.path))) }
    SelectionBar {
        selection: showPicks
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 16
        actions: [
            { id: "duplicate", label: qsTr("Duplicate") },
            { id: "delete", label: qsTr("Delete"), danger: true }
        ]
        onTriggered: (id) => {
            const picked = root.pickedShows()
            if (id === "duplicate") {
                for (const s of picked)
                    ShowService.duplicateShow(String(s.path))
                ShowService.refreshLibrary()
                showPicks.clear()
            } else if (id === "delete") {
                bulkDeleteConfirm.paths = picked.map((s) => String(s.path))
                bulkDeleteConfirm.open()
            }
        }
    }
    ConfirmDialog {
        id: bulkDeleteConfirm
        property var paths: []
        title: qsTr("Delete %n dynamic show(s)?", "", bulkDeleteConfirm.paths.length)
        message: qsTr("They move to the library's deleted folder, where they can be recovered.")
        confirmLabel: qsTr("Delete")
        onConfirmed: {
            for (const p of bulkDeleteConfirm.paths)
                ShowService.deleteShow(p)
            if (bulkDeleteConfirm.paths.indexOf(root.selectedPath) >= 0)
                root.selectedPath = ""
            ShowService.refreshLibrary()
            showPicks.clear()
            bulkDeleteConfirm.paths = []
            bulkDeleteConfirm.close()
        }
        onDismissed: bulkDeleteConfirm.close()
    }

    // ---- empty state + the New button ---------------------------------------------------
    Text {
        visible: root.items.length === 0
        anchors.centerIn: parent
        width: Math.min(parent.width - 40, 420)
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: qsTr("No dynamic shows yet — New dynamic show opens the Edit canvas. Whatever you place there goes on air exactly as placed.")
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.textSm
    }

    // (The New dynamic show button is FunctionsPane's own floating add button, shared with New
    // variable; it calls createShow().)

    // ---- right-click menu (Edit / Preview / Duplicate / Delete) -------------------------
    MenuCatcher { menu: cardMenu }
    DropdownPanel {
        id: cardMenu
        z: 50
        visible: false
        fitContentWidth: true
        model: [
            { id: "edit", label: qsTr("Edit") },
            { id: "preview", label: qsTr("Show in centre") },
            { id: "duplicate", label: qsTr("Duplicate") },
            { divider: true },
            { id: "delete", label: qsTr("Delete"), danger: true }
        ]
        onItemActivated: (label, item) => {
            cardMenu.visible = false
            const show = root.menuItem
            if (!show)
                return
            const path = String(show.path)
            switch (item && item.id ? String(item.id) : "") {
            case "edit": root.editRequested(path); break
            case "preview": root.showRequested(path, String(show.name ?? ""), root.category); break
            case "duplicate": ShowService.duplicateShow(path); break
            case "delete": deleteConfirm.pendingPath = path; deleteConfirm.pendingName = String(show.name ?? ""); deleteConfirm.open(); break
            }
        }
    }
    ConfirmDialog {
        id: deleteConfirm
        property string pendingPath: ""
        property string pendingName: ""
        title: qsTr("Delete “%1”?").arg(pendingName !== "" ? pendingName : qsTr("Unnamed"))
        message: qsTr("The show moves to the library's deleted folder, where it can be recovered.")
        confirmLabel: qsTr("Delete")
        onConfirmed: {
            if (pendingPath !== "")
                ShowService.deleteShow(pendingPath)
            if (root.selectedPath === pendingPath)
                root.selectedPath = ""
            pendingPath = ""
            deleteConfirm.close()
        }
        onDismissed: { pendingPath = ""; deleteConfirm.close() }
    }
}
