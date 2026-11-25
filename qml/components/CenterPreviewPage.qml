import QtQuick
import VGRPresenterUI

// ---- THE CENTRE PAGE: any tab's output frame, drawn big -----------------------------------------
// A reusable surface, not a Scripture/Table one. Whoever wants the middle column's big monitor PUSHES a frame
// (see ReferencePane.centerPreviewFrame) and withdraws it with null. The page composes nothing: it draws the
// frame it is handed, so the frame stays live — a template or option change in the pushing pane reaches this
// page through the pane's own bindings.
//
// The frame object is anything exposing:
//   blocks          []      — the composed blocks to draw (already built by the pusher)
//   background      string  — the slide's background ("" / "transparent" draws the checkerboard)
//   readingStyleId  string  — the reading walk's surface key ("" = no walk)
//   empty           bool    — true while nothing is picked (shows the hint instead of an empty frame)
//   emptyText       string  — optional; the hint's wording (defaults to this page's `emptyText`)
Item {
    id: root

    property var frame: null
    // The hint inside an empty frame; the pusher's tab can word it ("Pick a verse", "Pick a paragraph", ...).
    property string emptyText: qsTr("Pick something")

    // The page's own Close. The host routes it to the pusher (a reference pane withdraws its frame and records
    // the tab's answer), so closing from here is the same press as the pane's own Close.
    signal closeRequested()

    readonly property bool empty: root.frame === null || root.frame.empty === true

    Rectangle {
        id: frameBox

        // The frame IS the centre page's whole surface: the page is black, so whatever the column's shape the
        // frame reads as the page (see the stage fit below).
        anchors.fill: parent
        color: "#000000"
        clip: true

        // ---- THE FRAME FITS THE PAGE AT ANY APP SCALE ----------------------------------------------
        // The page is the box a `StageGrid.w x StageGrid.h` stage is fitted into: DesignPreview does the fit on
        // BOTH axes now (its `unit` is StageGrid.fitScale of the box, and the stage is centred in it), so the
        // frame is whole at every app scale and every window/column shape instead of losing its bottom to a
        // column narrower than the stage. The page is black, so the frame's spare edge reads as the page.
        DesignPreview {
            anchors.fill: parent
            blocks: root.frame ? (root.frame.blocks ?? []) : []
            background: root.frame ? (root.frame.background ?? "transparent") : "transparent"
            animateLineSteps: LiveOutputService.scrollMode
            // The pusher's own surface key: this page walks the very lines that tab's own preview walks.
            readingStyleId: root.frame ? String(root.frame.readingStyleId ?? "") : ""
            objectName: "selfTestCenterPreview"
        }

        // Hover comes from the shared PositionHoverArea (the app's own pointer tracking), so the Close appears the
        // same way the reference pane's own controls do — only while the pointer is on the page.
        PositionHoverArea {
            id: pageHover
            anchors.fill: parent
            showCursor: false
            clickEnabled: false        // the press belongs to the Close below
        }

        Item {
            id: closeButton
            objectName: "selfTestCenterPreviewPageClose"
            anchors.right: parent.right; anchors.top: parent.top
            anchors.rightMargin: 8; anchors.topMargin: 8
            width: 28; height: 28
            opacity: pageHover.hovered ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 120 } }

            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: Qt.rgba(0, 0, 0, 0.62)
                border.width: 1
                border.color: Theme.border
            }
            IconGlyph {
                anchors.centerIn: parent
                name: "close"
                color: Theme.controlInk
                width: 11; height: 11
            }
            PositionHoverArea {
                anchors.fill: parent
                onClicked: root.closeRequested()
            }
        }

        Text {
            visible: root.empty
            anchors.centerIn: parent
            text: (root.frame && root.frame.emptyText !== undefined) ? String(root.frame.emptyText)
                                                                  : root.emptyText
            color: Theme.textMuted
            font.family: Theme.fontFamily; font.pixelSize: 16
        }
    }
}
