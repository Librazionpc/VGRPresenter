import QtQuick
import VGRPresenterUI

// The + menu's Metadata picker: every field the registry knows, as a chip, laid
// out in the actions catalog's own card. It is NOT a modal — a chip is dragged
// out of it onto the slide — so it has no scrim and the screen keeps the canvas
// reachable underneath; while it is open the screen pushes AppCursor's blocker
// on it, and it owns the wheel (an unaccepted wheel would reach the catcher
// behind it, whose wheel means "dismiss").
//
// It is a LIST, so it behaves like one: the card stays a compact, fixed height
// and the fields scroll inside it, however many variables the show grows.
Rectangle {
    id: root

    objectName: "selfTestMetadataPalette"

    // Shown by the screen (the + menu's Metadata chip, and Escape).
    property bool open: false
    // The field under the pointer, for the screen's hint line ("" = none).
    property string hint: ""
    // How tall the field list may get before it scrolls. The card's chrome adds
    // ~190px; 420 keeps the whole card around 610 whatever the window holds.
    property real viewportCap: 420

    // A chip was clicked (the screen adds that field to the slide).
    signal fieldActivated(string token)
    // The pointer moved on/off a chip: what it draws.
    signal hintMoved(string text)
    signal closed()

    function closePalette() {
        root.closed()
    }

    // What the search narrows the registry to: an empty query is the whole list,
    // in the registry's own order (groups, then fields). A field matches on its
    // label, its token and the hint saying what it draws.
    function groupsMatching(query) {
        const q = String(query === undefined || query === null ? "" : query).trim().toLowerCase()
        if (q === "")
            return MetadataFields.paletteGroups
        const out = []
        for (const group of MetadataFields.paletteGroups) {
            const fields = []
            for (const field of group.fields) {
                const hay = (field.label + " " + field.token + " " + field.hint).toLowerCase()
                if (hay.indexOf(q) >= 0)
                    fields.push(field)
            }
            if (fields.length > 0)
                out.push({ name: group.name, family: group.family, fields: fields })
        }
        return out
    }

    // Where the fields start scrolled from, clamped to the list's real range.
    // Over the list itself the Flickable scrolls natively; this covers the card's
    // padding, the header and the footer, so the wheel scrolls anywhere on it.
    function scrollBy(dy) {
        if (!paletteFlick)
            return
        const max = Math.max(0, paletteFlick.contentHeight - paletteFlick.height)
        paletteFlick.contentY = Math.max(0, Math.min(max, paletteFlick.contentY - dy))
    }

    width: 660
    height: paletteCol.height + Theme.space6 * 2
    z: 1200
    radius: Theme.radiusXl
    color: Theme.surface
    border.color: Theme.border
    border.width: 1
    visible: open

    // The query is per opening: the next time the palette comes up it lists
    // everything again.
    onVisibleChanged: if (!visible) paletteSearch.clear()

    Rectangle {
        anchors.fill: parent
        anchors.margins: -3
        radius: parent.radius + 3
        color: "transparent"
        border.width: 3
        border.color: Qt.alpha(Theme.accent, 0.10)
        z: -1
    }
    // The lit top edge every raised card in this app wears.
    Rectangle {
        x: parent.radius
        y: 0
        width: parent.width - parent.radius * 2
        height: 1
        color: Qt.alpha(Theme.accentLight, 0.35)
    }

    MouseArea {
        id: paletteBackdrop
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.AllButtons
        cursorShape: Qt.ArrowCursor
        // THE WHEEL BELONGS TO THE CARD. Without this the unaccepted wheel fell
        // through to the screen-wide catcher behind the card, whose wheel means
        // "dismiss" — so scrolling the palette closed it.
        onWheel: (wheel) => {
            wheel.accepted = true
            root.scrollBy(wheel.pixelDelta.y !== 0 ? wheel.pixelDelta.y
                                                   : wheel.angleDelta.y / 3)
        }
    }

    Column {
        id: paletteCol
        x: Theme.space6
        y: Theme.space6
        width: root.width - Theme.space6 * 2
        spacing: Theme.space3

        // ---- the card's header: title, subtitle, close ----------------
        Item {
            width: paletteCol.width
            height: paletteTitleCol.height

            Column {
                id: paletteTitleCol
                width: parent.width - 34
                spacing: Theme.space1

                Text {
                    text: qsTr("Metadata")
                    color: Theme.textPrimary
                    font.family: Theme.editFont
                    font.pixelSize: Theme.textXl
                    font.weight: Font.DemiBold
                }
                Text {
                    width: parent.width
                    text: qsTr("click to add · drag onto the canvas")
                    color: Theme.textSecondary
                    font.family: Theme.editFont
                    font.pixelSize: Theme.textSm
                }
            }

            // The app's modal ✕ (one copy of the hit area, hover tint and glyph),
            // so the card wears the same mouse wiring as every dialog.
            ModalCloseButton {
                onClicked: root.closePalette()
            }
        }

        // ---- the shared search field, underlined like the actions catalog ----
        SearchField {
            id: paletteSearch
            uiFamily: Theme.editFont
            width: paletteCol.width
            height: 36
            accentUnderline: true
            placeholder: qsTr("Search fields")
            escapeTakesEmptyBox: true
            onEdited: {
                root.hint = ""
                root.hintMoved("")
            }
            onDismissed: root.closePalette()
        }

        // ---- the body: one scrolling viewport, capped like a list ----
        Item {
            id: paletteViewport
            width: paletteCol.width
            height: Math.min(paletteGroupsCol.height, root.viewportCap)

            Flickable {
                id: paletteFlick
                width: parent.width
                height: parent.height
                contentWidth: width
                contentHeight: paletteGroupsCol.height
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                // Its own wheel/flick handling is what scrolls the list (the wheel
                // scrolls wherever inside it the pointer sits); with the content
                // fitting there is nothing to grab, so it does not steal the
                // pointer at all.
                interactive: contentHeight > height + 1

                Column {
                    id: paletteGroupsCol
                    width: paletteFlick.width
                    spacing: 18          // between groups; chips space themselves

                    Repeater {
                        model: root.groupsMatching(paletteSearch.text)
                        delegate: Column {
                            id: metaGroup
                            required property var modelData
                            readonly property var groupFields: modelData.fields
                            width: paletteCol.width
                            spacing: 8

                            Row {
                                spacing: 7

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 3; height: 10
                                    radius: 1.5
                                    color: Qt.alpha(Theme.accent, 0.85)
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: metaGroup.modelData.name
                                    color: Theme.textSecondary
                                    font.family: Theme.editFont
                                    font.pixelSize: 10
                                    font.letterSpacing: 1.0
                                    font.bold: true
                                }
                            }

                            Flow {
                                width: parent.width
                                // Room to breathe: the chips were packed edge to edge.
                                spacing: 10

                                Repeater {
                                    model: groupFields
                                    delegate: Rectangle {
                                        id: metaChip
                                        required property var modelData
                                        readonly property string label: String(modelData.label)
                                        readonly property string token: String(modelData.token)
                                        objectName: "selfTestMetaChip_" + metaChip.token.replace(/[{}]/g, "")

                                        width: Math.max(metaLabelText.implicitWidth, metaTokenPill.width) + 26
                                        height: 46
                                        radius: Theme.radiusMd
                                        color: metaHover.hovered ? Qt.alpha(Theme.accent, 0.16)
                                                                 : Qt.alpha(Theme.chip, 0.45)
                                        border.width: 1
                                        border.color: metaHover.hovered ? Qt.alpha(Theme.accent, 0.55)
                                                                        : Qt.alpha(Theme.borderSubtle, 0.85)
                                        Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }
                                        Behavior on border.color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                                        Rectangle {
                                            visible: metaHover.hovered
                                            x: 0
                                            y: 12
                                            width: 3
                                            height: metaChip.height - 24
                                            radius: 1.5
                                            color: Theme.accent
                                        }

                                        Text {
                                            id: metaLabelText
                                            x: 12
                                            y: 7
                                            text: metaChip.label
                                            color: metaHover.hovered ? Theme.accentLight : Theme.textPrimary
                                            font.family: Theme.editFont
                                            font.pixelSize: 12
                                        }
                                        Rectangle {
                                            id: metaTokenPill
                                            x: 12
                                            y: 26
                                            height: 14
                                            width: metaTokenText.implicitWidth + 10
                                            radius: 4
                                            color: Qt.alpha(Theme.windowBg, 0.6)

                                            Text {
                                                id: metaTokenText
                                                anchors.centerIn: parent
                                                text: metaChip.token
                                                color: Theme.textMuted
                                                font.family: FontService.monoFamily
                                                font.pixelSize: 9
                                            }
                                        }

                                        DragSource {
                                            anchors.fill: parent
                                            label: metaChip.label
                                            payload: ({
                                                kind: "metadata",
                                                items: [ { ref: metaChip.token, name: metaChip.label } ]
                                            })
                                            onActivated: root.fieldActivated(metaChip.token)
                                        }
                                        PositionHoverArea {
                                            id: metaHover
                                            anchors.fill: parent
                                            showCursor: true
                                            cursorShape: Qt.PointingHandCursor
                                            clickEnabled: false
                                            onEntered: {
                                                root.hint = metaChip.modelData.hint
                                                root.hintMoved(root.hint)
                                            }
                                            onExited: {
                                                if (root.hint !== metaChip.modelData.hint)
                                                    return
                                                root.hint = ""
                                                root.hintMoved("")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        visible: root.groupsMatching(paletteSearch.text).length === 0
                        width: paletteCol.width
                        height: 64
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: qsTr("No field matches “%1”").arg(paletteSearch.text.trim())
                        color: Theme.textMuted
                        font.family: Theme.editFont
                        font.pixelSize: Theme.textSm
                    }
                }
            }

            AppScrollBar {
                x: paletteFlick.width - width
                y: 0
                height: paletteFlick.height
                flickable: paletteFlick
            }
        }

        Rectangle {
            width: paletteCol.width
            height: 28          // two lines of 10px, reserved whether used or not
            radius: Theme.radiusMd
            color: Qt.alpha(Theme.inset, 0.85)

            Row {
                x: 9
                width: parent.width - 18
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 5; height: 5
                    radius: 2.5
                    color: Theme.textMuted
                }
                Text {
                    width: parent.width - 12
                    text: root.hint
                    color: Theme.textSecondary
                    font.family: Theme.editFont
                    font.pixelSize: 10
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
            }
        }
    }
}
