import QtQuick
import VGRPresenterUI

// BOX-DRAG SELECTION for a list or grid. Declared INSIDE the list's Flickable / ListView / GridView (so it
// lands in the content and scrolls with it) at z -1, under the rows: a press on BLANK space — the gaps,
// the margins, below the last row — starts a box; a press on a row stays the row's (its click, its drag
// onto the wall). Dragging past the top or bottom edge scrolls the list. Ctrl keeps what was selected and
// adds the box to it; a plain click on blank space clears the selection.
//
// Which items the box covers is worked out from geometry, so rows a ListView has not built (scrolled out
// of view) are found too:
//   * a GridView: its cells (cellWidth x cellHeight, left to right),
//   * a ListView: its rows, `rowHeight` tall plus the view's spacing, top to bottom,
//   * anything else (a Flickable over a Column / Flow): the built items under `container` that carry a
//     non-empty `selectionKey`.
// The key of the item at index i comes from `keyAt(i)` (views) or the item's own `selectionKey`.
Item {
    id: root

    required property Flickable flickable
    required property SelectionModel selection
    // A plain click on blank space (no drag, no Ctrl / Shift), in the content's coordinates. A surface that
    // also answers clicks on its background takes them from HERE: a TapHandler of its own on the same area
    // claims every press, and the box never starts (Settings · Routing's "click a wire" did exactly that).
    signal blankClicked(real x, real y)
    // Views: the item count and the key of item i.
    property int count: 0
    property var keyAt: null
    // ListView: one row's height (the delegate's own, spacing added from the view).
    property real rowHeight: 32
    // Children mode: the item whose children (and their children) are the selectable items.
    property Item container: null


    // Always in the list's scrolling content, wherever it is declared (a card's body, a Column...).
    parent: root.flickable ? root.flickable.contentItem : null
    z: -1
    x: 0
    y: 0
    width: Math.max(root.flickable.contentWidth, root.flickable.width)
    height: Math.max(root.flickable.contentHeight, root.flickable.height)

    readonly property bool dragging: area.dragging

    function _isGrid() { return root.flickable.cellWidth !== undefined && root.flickable.cellHeight !== undefined }
    function _isList() { return !root._isGrid() && root.flickable.orientation !== undefined && root.keyAt !== null }

    // The keys inside the rectangle (in this item's coordinates = the content's).
    function keysIn(x0, y0, x1, y1) {
        const out = []
        if (root._isGrid() && root.keyAt) {
            const cw = Number(root.flickable.cellWidth), ch = Number(root.flickable.cellHeight)
            const cols = Math.max(1, Math.floor(root.flickable.width / cw))
            for (let i = 0; i < root.count; ++i) {
                const cx = (i % cols) * cw, cy = Math.floor(i / cols) * ch
                if (cx < x1 && cx + cw > x0 && cy < y1 && cy + ch > y0)
                    out.push(root.keyAt(i))
            }
            return out
        }
        if (root._isList()) {
            const step = root.rowHeight + Number(root.flickable.spacing ?? 0)
            const first = Math.max(0, Math.floor(y0 / step))
            const last = Math.min(root.count - 1, Math.floor((y1 - 0.001) / step))
            for (let i = first; i <= last; ++i) {
                const top = i * step
                if (top < y1 && top + root.rowHeight > y0)
                    out.push(root.keyAt(i))
            }
            return out
        }
        const walk = (item, depth) => {
            if (!item || depth > 3)
                return
            for (const c of item.children) {
                if (!c || !c.visible)
                    continue
                const key = c.selectionKey !== undefined ? String(c.selectionKey) : ""
                if (key !== "") {
                    const p = c.mapToItem(root, 0, 0)
                    if (p.x < x1 && p.x + c.width > x0 && p.y < y1 && p.y + c.height > y0)
                        out.push(key)
                } else {
                    walk(c, depth + 1)
                }
            }
        }
        walk(root.container, 0)
        return out
    }

    // The box, drawn in the content.
    Rectangle {
        id: band
        visible: area.dragging
        x: Math.min(area.startX, area.endX)
        y: Math.min(area.startY, area.endY)
        width: Math.abs(area.endX - area.startX)
        height: Math.abs(area.endY - area.startY)
        color: Qt.alpha(Theme.accent, 0.14)
        border.width: 1
        border.color: Qt.alpha(Theme.accent, 0.8)
        radius: 2
    }

    MouseArea {
        id: area
        anchors.fill: parent
        enabled: root.enabled
        acceptedButtons: Qt.LeftButton
        // The list must not take the drag for a scroll.
        preventStealing: true
        property real startX: 0
        property real startY: 0
        property real endX: 0
        property real endY: 0
        property bool dragging: false
        property var base: []
        property real lastViewY: 0   // the pointer in the VIEW, for the edge scroll

        function update() {
            const hits = root.keysIn(Math.min(startX, endX), Math.min(startY, endY),
                                     Math.max(startX, endX), Math.max(startY, endY))
            root.selection.set(area.base.concat(hits))
        }
        property bool refusedThisDrag: false
        onPressed: (mouse) => {
            startX = endX = mouse.x
            startY = endY = mouse.y
            dragging = false
            refusedThisDrag = false
            base = (mouse.modifiers & Qt.ControlModifier) ? root.selection.keys.slice() : []
        }
        onPositionChanged: (mouse) => {
            endX = Math.max(0, Math.min(root.width, mouse.x))
            endY = Math.max(0, Math.min(root.height, mouse.y))
            lastViewY = mouse.y - root.flickable.contentY
            // A LIST THAT TAKES NO MULTI-SELECTION (SelectionModel.allowed false): no box, nothing picked —
            // the drag is told why, once (SelectionModel.refuse names the tab).
            if (!root.selection.allowed) {
                if (!refusedThisDrag && Math.abs(endX - startX) + Math.abs(endY - startY) >= 6) {
                    refusedThisDrag = true
                    root.selection.refuse()
                }
                return
            }
            if (!dragging && Math.abs(endX - startX) + Math.abs(endY - startY) >= 6) {
                dragging = true
                AppCursor.push(Qt.CrossCursor, root, AppCursor.priorityPressed)
            }
            if (dragging)
                update()
        }
        onReleased: (mouse) => {
            // A plain click on blank space clears; a Ctrl / Shift click there belongs to the row's own
            // selection click (a row without a mouse area of its own lets the press through to here too).
            if (!dragging && !(mouse.modifiers & (Qt.ControlModifier | Qt.ShiftModifier))) {
                root.selection.clear()
                root.blankClicked(mouse.x, mouse.y)
            }
            finish()
        }
        onCanceled: finish()
        function finish() {
            if (dragging)
                AppCursor.pop(root)
            dragging = false
            base = []
        }
    }

    // Past the edge while dragging: the list scrolls, and the box grows with it.
    Timer {
        interval: 30
        repeat: true
        running: area.dragging
        onTriggered: {
            const f = root.flickable
            const edge = 28
            let dy = 0
            if (area.lastViewY < edge)
                dy = -Math.min(24, (edge - area.lastViewY) / 2)
            else if (area.lastViewY > f.height - edge)
                dy = Math.min(24, (area.lastViewY - (f.height - edge)) / 2)
            if (dy === 0)
                return
            const maxY = Math.max(0, f.contentHeight - f.height)
            const next = Math.max(0, Math.min(maxY, f.contentY + dy))
            if (next === f.contentY)
                return
            const moved = next - f.contentY
            f.contentY = next
            area.endY = Math.max(0, Math.min(root.height, area.endY + moved))
            area.update()
        }
    }
}
