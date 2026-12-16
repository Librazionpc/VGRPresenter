import QtQuick
import QtQuick.Controls
// Qt Quick Dialogs: the system's own picker, and Qt's drawn one when the desktop has none (Linux without a
// portal / GTK / KDE theme). Qt.labs.platform fell back to Qt Widgets there, which this app does not ship.
import QtQuick.Dialogs as Dialogs
import VGRPresenterUI

Item {
    id: root
    z: ModalStack.base
    // The same layer as every other popup, so the z above really decides who is on top.
    parent: Overlay.overlay

    // Resolved automatically from ModalStack's open-dialog stack — see
    // ModalCard.qml's identical property for the full explanation.
    readonly property Item blurSource: ModalStack.blurSourceFor(dialogCard)

    property bool open: false
    signal closed()

    // "" = the main page, "freeshow_more" = the rest of FreeShow's own formats
    property string page: ""
    property string pendingFormat: ""
    property string pendingFilter: ""
    // "Paste from clipboard" is in flight (the read is on a worker; the answer
    // arrives on ImportService.clipboardImported — see the Connections below).
    property bool awaitingClipboard: false

    // ---- Esc = close (qml/settings/Hotkeys.qml) ---------------------------
    // No accept: this dialog has no Save button — the flow completes by picking
    // a format, so Enter stays with the focused field/list.
    property int hotkeyScope: 0
    anchors.fill: parent
    visible: root.open
    onOpenChanged: {
        if (open) {
            root.page = ""
            root.z = ModalStack.nextZ()
            ModalStack.push(dialogCard)
        } else {
            ModalStack.pop(dialogCard)
        }
        if (root.open && root.hotkeyScope === 0) {
            root.hotkeyScope = Hotkeys.open({
                name: qsTr("Import"),
                cancel: function () { root.closed() }
            })
        } else if (!root.open && root.hotkeyScope !== 0) {
            Hotkeys.close(root.hotkeyScope)
            root.hotkeyScope = 0
        }
    }
    Component.onDestruction: { Hotkeys.close(root.hotkeyScope); ModalStack.pop(dialogCard) }

    readonly property var formats: ImportService.formats
    function inSection(name, primaryOnly, restOnly) {
        return root.formats.filter((f) => f.section === name && (!primaryOnly || f.primary) && (!restOnly || !f.primary))
    }

    // Opens the file picker for a format (after showing its note, if it has one).
    function pick(format) {
        if (!format.available)
            return
        if (format.tutorial !== "")
            EventBus.notify(format.tutorial, "info", format.name, "import.tutorial")
        root.pendingFormat = format.id
        root.pendingFilter = format.filter
        picker.nameFilters = [format.filter]
        picker.open()
    }

    function finish(answer) {
        if (answer.started) return
        if (answer.ok)
            root.closed()
    }

    Connections {
        target: ImportService
        function onFinished(answer) {
            if (answer.ok) root.closed()
        }
        function onClipboardImported(result) {
            if (!root.awaitingClipboard)
                return
            root.awaitingClipboard = false
            root.finish(result)
        }
    }

    Dialogs.FileDialog {
        id: picker
        title: qsTr("Import")
        fileMode: Dialogs.FileDialog.OpenFiles
        onAccepted: {
            const urls = picker.selectedFiles.map((u) => u.toString())
            root.finish(ImportService.importFiles(root.pendingFormat, urls))
        }
    }

    ModalScrim {
        anchors.fill: parent
        blurSource: root.blurSource
        onDismissed: root.closed()
    }

    // One format: an icon tile, its name, and a "Soon" chip while its converter is not written.
    component FormatCard: Rectangle {
        id: card
        required property var format
        property bool wide: false
        width: 200
        height: 66
        radius: Theme.radiusLg
        color: hover.hovered && card.format.available ? Theme.hoverBg : Theme.card
        border.color: hover.hovered && card.format.available ? Qt.alpha(Theme.accent, 0.55) : Theme.borderSubtle
        border.width: 1
        opacity: card.format.available ? 1 : 0.5

        GlyphTile {
            id: formatTile
            x: 11; anchors.verticalCenter: parent.verticalCenter
            glyph: card.format.icon
            tint: card.format.available ? Theme.accentLight : Theme.textMuted
        }
        Column {
            anchors.left: formatTile.right; anchors.leftMargin: 11
            anchors.right: parent.right; anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2
            Text {
                width: parent.width
                text: card.format.name
                color: Theme.textPrimary; elide: Text.ElideRight
                font.family: Theme.fontFamily; font.pixelSize: 15; font.weight: Font.DemiBold
            }
            Text {
                visible: !card.format.available
                text: qsTr("Coming soon")
                color: Theme.warning
                font.family: Theme.fontFamily; font.pixelSize: 12
            }
            Text {
                visible: card.format.available && card.format.description !== ""
                width: parent.width
                text: card.format.description
                color: Theme.textMuted; elide: Text.ElideRight
                font.family: Theme.fontFamily; font.pixelSize: 12
            }
        }
        HoverHandler { id: hover; cursorShape: card.format.available ? Qt.PointingHandCursor : Qt.ArrowCursor }
        TapHandler { onTapped: root.pick(card.format) }
    }

    // A section's small caps heading, with room above it.
    component Rule: Item {
        property string title: ""
        width: parent.width; height: 28
        SectionLabel { anchors.bottom: parent.bottom; anchors.bottomMargin: 2; text: parent.title }
    }

    // An outlined action button (Paste from clipboard, Back...).
    component ActionButton: Rectangle {
        id: btn
        property string text: ""
        signal clicked()
        width: parent.width; height: 40; radius: 8
        color: Theme.rowBg
        border.color: Theme.borderSubtle
        // The shared hover layer (declared before the label so the text stays
        // crisp): the button rests on its own colour and one layer fades in.
        HoverGlow {
            anchors.fill: parent
            radius: parent.radius
            hovered: btnHover.hovered
            glowColor: Theme.hoverBg
        }
        Text { anchors.centerIn: parent; text: btn.text; color: Theme.textPrimary; font.family: Theme.fontFamily; font.pixelSize: 15 }
        HoverHandler { id: btnHover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: btn.clicked() }
    }

    Rectangle {
        id: dialogCard
        objectName: root.objectName === "" ? "" : root.objectName + "_card"
        anchors.centerIn: parent
        scale: AppScale.cardScale(dialogCard)
        transformOrigin: Item.Center
        width: Math.min(parent.width - 48, 900)
        height: Math.min(parent.height - 48, 720)
        radius: 14
        color: Theme.surface
        border.color: Theme.border
        border.width: 1
        clip: true

        // Swallows clicks so they don't fall through to the scrim behind it.
        MouseArea { anchors.fill: parent; onClicked: {} }

        // ---- title ----
        Item {
            id: header
            x: 24; y: 18; width: parent.width - 48; height: 46

            Rectangle {
                visible: root.page !== ""
                anchors.verticalCenter: parent.verticalCenter
                width: 28; height: 28; radius: 7
                color: "transparent"
                // Paint before the glyph: the glow's wash is opaque, so declared
                // after it, it would cover the icon.
                HoverGlow {
                    anchors.fill: parent
                    radius: parent.radius
                    hovered: backHover.hovered
                    glowColor: Theme.hoverBg
                }
                IconGlyph { anchors.centerIn: parent; name: "chevronRight"; rotation: 180; color: Theme.textSecondary; width: 12; height: 12 }
                HoverHandler { id: backHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: root.page = "" }
            }
            Column {
                x: root.page !== "" ? 36 : 0
                width: parent.width - x - 40
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4
                Text {
                    width: parent.width
                    text: root.page === "freeshow_more" ? qsTr("More FreeShow formats") : qsTr("Import")
                    color: Theme.textPrimary
                    elide: Text.ElideRight
                    font.family: Theme.fontFamily; font.pixelSize: Theme.textXl; font.weight: Font.DemiBold
                }
                Text {
                    width: parent.width
                    text: qsTr("Choose what you are bringing in, then pick the files.")
                    color: Theme.textMuted
                    elide: Text.ElideRight
                    font.family: Theme.fontFamily; font.pixelSize: Theme.textSm
                }
            }
            Rectangle {
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                width: 28; height: 28; radius: 7
                color: "transparent"
                // Paint before the glyph (the wash is opaque).
                HoverGlow {
                    anchors.fill: parent
                    radius: parent.radius
                    hovered: closeHover.hovered
                    glowColor: Theme.hoverBg
                }
                IconGlyph { anchors.centerIn: parent; name: "close"; color: Theme.textSecondary; width: 10; height: 10 }
                HoverHandler { id: closeHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: root.closed() }
            }
        }
        Rectangle { x: 0; y: header.y + header.height + 12; width: parent.width; height: 1; color: Theme.border }

        Flickable {
            id: importFlick
            x: 0; y: header.y + header.height + 13
            width: parent.width; height: parent.height - y
            clip: true
            contentHeight: body.height + 32
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: body
                x: 24; y: 16
                width: parent.width - 48
                spacing: 10

                // ---------- the rest of FreeShow's own formats ----------
                Flow {
                    visible: root.page === "freeshow_more"
                    width: parent.width; spacing: 8
                    Repeater {
                        model: root.inSection("freeshow", false, true)
                        delegate: FormatCard { required property var modelData; format: modelData; width: (body.width - 16) / 3 }
                    }
                }

                // ---------- the main page ----------
                Column {
                    visible: root.page === ""
                    width: parent.width
                    spacing: 10

                    // FreeShow's own files, and "More options"
                    Flow {
                        width: parent.width; spacing: 8
                        Repeater {
                            model: root.inSection("freeshow", true, false)
                            delegate: FormatCard { required property var modelData; format: modelData; width: (body.width - 16) / 3 }
                        }
                        Rectangle {
                            width: (body.width - 16) / 3; height: 66; radius: Theme.radiusLg
                            color: moreHover.hovered ? Theme.hoverBg : Theme.card
                            border.color: moreHover.hovered ? Qt.alpha(Theme.accent, 0.55) : Theme.borderSubtle
                            Text { x: 16; anchors.verticalCenter: parent.verticalCenter; text: qsTr("More options"); color: Theme.textPrimary; font.family: Theme.fontFamily; font.pixelSize: 15 }
                            IconGlyph { anchors.right: parent.right; anchors.rightMargin: 16; anchors.verticalCenter: parent.verticalCenter; name: "chevronRight"; color: Theme.textSecondary; width: 12; height: 12 }
                            HoverHandler { id: moreHover; cursorShape: Qt.PointingHandCursor }
                            TapHandler { onTapped: root.page = "freeshow_more" }
                        }
                    }

                    ActionButton {
                        text: qsTr("Paste from clipboard")
                        onClicked: {
                            root.awaitingClipboard = true
                            ImportService.importClipboard()
                        }
                    }

                    Rule { title: qsTr("Media import") }
                    Flow {
                        width: parent.width; spacing: 8
                        Repeater {
                            model: root.inSection("media", false, false)
                            delegate: FormatCard { required property var modelData; format: modelData; width: (body.width - 16) / 3 }
                        }
                    }

                    Rule { title: qsTr("Text import") }
                    Flow {
                        width: parent.width; spacing: 8
                        Repeater {
                            model: root.inSection("text", false, false)
                            delegate: FormatCard { required property var modelData; format: modelData; width: (body.width - 16) / 3 }
                        }
                    }

                    Rule { title: qsTr("Scripture") }
                    Flow {
                        width: parent.width; spacing: 8
                        Repeater {
                            model: root.inSection("bible", false, false)
                            delegate: FormatCard { required property var modelData; format: modelData; width: (body.width - 16) / 3 }
                        }
                    }

                    Rule { title: qsTr("Calendar") }
                    Flow {
                        width: parent.width; spacing: 8
                        Repeater {
                            model: root.inSection("calendar", false, false)
                            delegate: FormatCard { required property var modelData; format: modelData; width: (body.width - 16) / 3 }
                        }
                    }
                }
            }

            // All the format sections overflow the dialog — real scrollbar,
            // not wheel-only.
            AppScrollBar {
                flickable: importFlick
                anchors.top: parent.top; anchors.bottom: parent.bottom
                anchors.right: parent.right; anchors.rightMargin: 3
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: ImportService.busy
        color: Qt.alpha(Theme.windowBg, 0.9)

        MouseArea { anchors.fill: parent }   // block interaction while importing

        Rectangle {
            width: 320; height: 108
            anchors.centerIn: parent
            radius: 10
            color: Theme.rowBg
            border.color: Theme.borderSubtle
            border.width: 1

            Column {
                anchors.fill: parent
                anchors.margins: 18
                spacing: 12
                Text {
                    width: parent.width
                    text: qsTr("Importing…")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily; font.pixelSize: 15; font.weight: Font.DemiBold
                }
                Text {
                    width: parent.width
                    text: ImportService.status
                    color: Theme.textMuted
                    elide: Text.ElideRight
                    font.family: Theme.fontFamily; font.pixelSize: 13
                }
                Rectangle {
                    width: parent.width; height: 6; radius: 3
                    color: Theme.chip
                    Rectangle {
                        width: Math.max(parent.width * ImportService.progress, 6)
                        height: parent.height
                        radius: 3
                        color: Theme.accentLight
                        Behavior on width { NumberAnimation { duration: 120 } }
                    }
                }
            }
        }
    }
}