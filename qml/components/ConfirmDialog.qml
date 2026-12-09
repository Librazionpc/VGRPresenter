import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Reusable confirm dialog: dim scrim + centered card, one decision slot.
// Caller supplies title/body/button labels and reacts to confirmed()/dismissed().
Item {
    id: root
    // Shared top-level modal layer: keep the scrim and card above the page
    // so clicks and hover never reach the controls behind the dialog.
    z: 30000

    property string title: ""
    property string message: ""
    property string confirmLabel: "Delete"
    property string cancelLabel: "Cancel"
    // "danger" renders the confirm button red; anything else uses primary styling.
    property string confirmVariant: "danger"
    // The tile's glyph: a bin for what deletes, otherwise a plain "i". A caller may name its own.
    property string glyph: root.confirmLabel.startsWith("Delete") || root.confirmLabel.startsWith("Remove") ? "trash" : "info"
    // An optional SECOND answer between Cancel and the confirm button ("Keep shows" beside "Delete
    // shows"): shown only when it has a label, answered through alternate().
    property string alternateLabel: ""
    property string alternateVariant: "secondary"

    signal confirmed()
    signal dismissed()
    signal alternate()

    // Same as NameDialog: window-level, so a card that cannot fit the pane that
    // declares it still stays inside the window (see the modal-fit scenario in
    // qml/Main.qml and tools/selftest/run_modal_fit_test.sh).
    parent: Overlay.overlay
    // The scrim below is NOT scaled (see AppScale.qml): it IS the dialog's black
    // box, and a scale on this root shrinks it away from the window's own edges.
    // The app scale goes on the CARD instead (same as NameDialog).
    anchors.fill: parent
    visible: opacity > 0
    enabled: opacity > 0
    opacity: shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 130 } }

    property bool shown: false
    function open() { shown = true; openCount = openCount + 1 }
    function close() { shown = false }

    // Bumps on every open so callers with stale contexts (item deleted while
    // dialog was up) can reset their bindings via onOpenCountChanged.
    property int openCount: 0

    // ---- Esc = dismiss, Enter = confirm (qml/settings/Hotkeys.qml) --------
    // Esc means what the scrim and the Cancel button mean. Enter is claimed
    // ONLY for a non-destructive confirm: a "Delete this?" answered by a stray
    // Enter is the one thing this dialog exists to prevent, so its accept is
    // null and Enter falls through to whatever has focus.
    property int hotkeyScope: 0
    onShownChanged: {
        // Above whatever dialog is already up: a flat z would open this BEHIND an Edit/Add card (ModalCard bumps its own
        // z on every open), which is how the colour card appeared below the Edit Style card.
        if (root.shown)
            root.z = ModalStack.nextZ()
        if (root.shown && root.hotkeyScope === 0) {
            root.hotkeyScope = Hotkeys.open({
                name: root.title !== "" ? root.title : "Confirm",
                cancel: function () { root.dismissed() },
                accept: root.confirmVariant !== "danger" ? function () { root.confirmed() } : null
            })
        } else if (!root.shown && root.hotkeyScope !== 0) {
            Hotkeys.close(root.hotkeyScope)
            root.hotkeyScope = 0
        }
    }
    Component.onDestruction: Hotkeys.close(root.hotkeyScope)

    // Shared scrim — also consumes wheel events so scrolling can't leak
    // into the page's Flickable behind the dialog.
    ModalScrim {
        anchors.fill: parent
        onDismissed: root.dismissed()
    }

    Rectangle {
        id: card
        // Hook for the modal-fit scenario — same convention as ModalCard's card.
        objectName: root.objectName === "" ? "" : root.objectName + "_card"
        // The app's one scale, on the card (see AppScale.qml) — never on the root,
        // whose scrim has to stay window-sized.
        scale: AppScale.cardScale(card)
        transformOrigin: Item.Center
        width: Math.max(420, buttonRow.implicitWidth + 2 * Theme.space6)
        height: dialogCol.implicitHeight + 2 * Theme.space6
        anchors.centerIn: parent
        radius: Theme.radiusLg
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        Column {
            id: dialogCol
            x: Theme.space6
            y: Theme.space6
            width: parent.width - 2 * Theme.space6
            spacing: Theme.space5

            // The question beside a tile that says what sort it is: red for something that deletes or discards.
            Item {
                width: parent.width
                height: Math.max(glyphTile.height, wording.height)

                GlyphTile {
                    id: glyphTile
                    glyph: root.glyph
                    tint: root.confirmVariant === "danger" ? Theme.dangerLight : Theme.accentLight
                }
                Column {
                    id: wording
                    anchors.left: glyphTile.right
                    anchors.leftMargin: 14
                    anchors.right: parent.right
                    spacing: 6

                    Text {
                        width: parent.width
                        text: root.title
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textLg
                        font.weight: Font.DemiBold
                        color: Theme.textPrimary
                        wrapMode: Text.WordWrap
                    }
                    Text {
                        width: parent.width
                        visible: root.message !== ""
                        text: root.message
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                        color: Theme.textSecondary
                        wrapMode: Text.WordWrap
                    }
                }
            }

            Row {
                id: buttonRow
                anchors.right: parent.right
                spacing: Theme.space3

                AppButton {
                    text: root.cancelLabel
                    variant: "secondary"
                    onClicked: root.dismissed()
                }
                AppButton {
                    visible: root.alternateLabel !== ""
                    text: root.alternateLabel
                    variant: root.alternateVariant
                    onClicked: root.alternate()
                }
                AppButton {
                    text: root.confirmLabel
                    variant: root.confirmVariant
                    onClicked: root.confirmed()
                }
            }
        }
    }
}
