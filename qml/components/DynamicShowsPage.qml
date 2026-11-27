import QtQuick
import VGRPresenterUI

// DYNAMIC SHOWS (Functions · Dynamic shows): shows that are drawn entirely on the Edit canvas and go
// on air exactly as drawn — no template lays them out, no auto-fit resizes their text, so a variable
// block (the on-air list, a timer, anything) stays where it was placed.
//
// They are ordinary shows kept in their own library category ("Dynamic shows"), so saving, editing,
// duplicating and deleting are the Shows library's own, and the Show centre recognises the category
// and skips templating (ShowCenter.isDynamic). This page is the grid of them: a live thumbnail per
// show (drawn from the show's own first slide, so a variable block shows its current value), the name
// under it, a double-click to open it on the Edit canvas, and a right-click menu.
Item {
    id: root

    // The library category every dynamic show lives in (ShowCenter reads the same name).
    readonly property string category: "Dynamic shows"

    signal showRequested(string path, string name, string category)   // preview it in the centre page
    signal editRequested(string path)                                 // open it on the Edit canvas

    // The shows in the category, re-read whenever the library changes.
    readonly property var items: {
        void ShowService.libraryShows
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

    // ---- the grid -----------------------------------------------------------------------
    Flickable {
        id: flick
        anchors.fill: parent
        anchors.margins: 16
        anchors.bottomMargin: 8
        clip: true
        contentHeight: grid.height + 80
        boundsBehavior: Flickable.StopAtBounds

        Flow {
            id: grid
            width: flick.width - 12
            spacing: 12

            Repeater {
                model: root.items

                delegate: Item {
                    id: card
                    required property var modelData
                    readonly property string path: String(modelData.path)
                    readonly property bool selected: root.selectedPath === card.path || card.picked
                    // The multi-selection reads this card's key (MarqueeSelect walks the Flow for it).
                    readonly property string selectionKey: card.path
                    readonly property bool picked: { void showPicks.map; return showPicks.isSelected(card.path) }
                    // The show's first slide, as authored (a dynamic show is never templated).
                    readonly property var peeked: {
                        ShowService.peekRevision
                        return ShowService.peekShow(card.path)
                    }
                    readonly property var slide: {
                        const slides = peeked && peeked.ok && peeked.show ? (peeked.show.slides ?? []) : []
                        return slides.length > 0 ? slides[0] : null
                    }
                    // Only a slide with a clock or timer needs a ticking `now`.
                    readonly property bool hasLiveContent: !!card.slide
                        && (card.slide.blocks ?? []).some((b) => b.kind === "clock" || b.kind === "timer")
                    LiveClock { id: ticker; running: card.hasLiveContent }

                    width: 220
                    height: thumb.height + nameRow.height + 10

                    Rectangle {
                        anchors.fill: parent
                        radius: 8
                        color: card.picked ? Qt.alpha(Theme.accent, 0.14) : Theme.surface
                        border.width: card.picked ? 2 : card.selected ? 1.4 : 1
                        border.color: card.selected ? Theme.accent : Theme.border
                        Behavior on border.color { ColorAnimation { duration: Theme.hoverFade } }
                    }

                    // The live thumbnail.
                    Rectangle {
                        id: thumb
                        x: 5; y: 5
                        width: parent.width - 10
                        height: StageGrid.heightForWidth(width)
                        radius: 4
                        clip: true
                        color: "#000"
                        DesignPreview {
                            width: parent.width
                            showBindPlaceholders: false
                            blocks: card.slide ? (card.slide.blocks ?? []) : []
                            background: card.slide ? (card.slide.background ?? "transparent") : "transparent"
                            showCheckerboard: !card.slide || String(card.slide.background ?? "transparent") === "transparent"
                            now: ticker.now
                        }
                    }

                    Item {
                        id: nameRow
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: thumb.bottom
                        anchors.topMargin: 4
                        height: 22
                        Text {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            verticalAlignment: Text.AlignVCenter
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: String(card.modelData.name ?? "") !== "" ? String(card.modelData.name) : qsTr("Unnamed")
                            font.italic: String(card.modelData.name ?? "") === ""
                            color: card.selected ? Theme.textPrimary : Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.textSm
                        }
                    }

                    HoverGlow {
                        anchors.fill: parent
                        radius: 8
                        hovered: cardHover.hovered
                        glowColor: Theme.hoverBg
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
                            root.selectedPath = card.path
                            root.showRequested(card.path, String(card.modelData.name ?? ""), root.category)
                        }
                        onDoubleClicked: root.editRequested(card.path)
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
            }
        }
        MarqueeSelect {
            flickable: flick
            selection: showPicks
            container: grid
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
