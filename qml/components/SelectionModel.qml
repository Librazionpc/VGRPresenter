import QtQuick
import VGRPresenterUI

// WHICH ITEMS OF ONE LIST ARE SELECTED — the shared multi-select state behind every list that offers it
// (Shows, Overlays, Templates, Dynamic shows, Variables, the Settings lists). One per list.
//
// A key is the item's own stable id as a string (a show's path, a design's id, a variable's id). The list
// reads `isSelected(key)` in its delegate; MarqueeSelect (the box drag) and the row clicks write it.
//
//   Plain click        -> handled by the list as before; it clears the selection (see clickWith)
//   Ctrl + click       -> adds / removes that one item
//   Shift + click      -> selects everything from the last clicked item to this one
//   Esc                -> clears (while anything is selected)
QtObject {
    id: root

    // The selected keys, in the order they were added. Read `count` / `isSelected`; write through the functions.
    property var keys: []
    // A lookup of the same keys (what a delegate's binding reads: one property, re-read on every change).
    property var map: ({})
    readonly property int count: root.keys.length
    // The item a Shift+click measures its range from (the last item clicked).
    property string anchorKey: ""
    // What the Esc scope is called in the hotkey list ("" = no Esc handling).
    property string name: "Selection"

    // ---- A LIST THAT DOES NOT TAKE A MULTI-SELECTION ------------------------------------------------
    // Some lists are worked one item at a time (Overlays, Media: an item is taken on air, not batched), so
    // picking several would leave the operator with a selection nothing acts on. There `allowed` is false:
    // a Ctrl / Shift click or a box drag picks NOTHING and says so once, naming the tab (`place`).
    // Decided here, once, for every list — a page only sets the two properties.
    property bool allowed: true
    property string place: ""      // the tab's name in the notice ("Overlays", "Media")
    function refuse() {
        EventBus.notify(root.place !== ""
                            ? qsTr("Selecting several items isn't available in %1 — work with one at a time.").arg(root.place)
                            : qsTr("Selecting several items isn't available here — work with one at a time."),
                        "info", root.place !== "" ? root.place : qsTr("Selection"), "selection.refused." + root.place)
    }

    signal changed()

    function _store(list) {
        const seen = {}
        const out = []
        for (const k of list) {
            const s = String(k)
            if (s === "" || seen[s])
                continue
            seen[s] = true
            out.push(s)
        }
        root.keys = out
        root.map = seen
        root.changed()
    }
    function isSelected(key) { return root.map[String(key)] === true }
    function set(list) { root._store(list || []) }
    function clear() {
        if (root.keys.length > 0)
            root._store([])
    }
    function add(list) { root._store(root.keys.concat(list || [])) }
    function toggle(key) {
        const k = String(key)
        root.anchorKey = k
        root._store(root.isSelected(k) ? root.keys.filter((x) => x !== k) : root.keys.concat([k]))
    }
    // Everything between the anchor and `key` in the list's own order (`ordered`: every key, top to bottom).
    function selectRange(ordered, key, additive) {
        const k = String(key)
        const list = (ordered || []).map(String)
        const a = list.indexOf(root.anchorKey)
        const b = list.indexOf(k)
        if (a < 0 || b < 0) {
            root.toggle(k)
            return
        }
        const span = list.slice(Math.min(a, b), Math.max(a, b) + 1)
        root._store(additive ? root.keys.concat(span) : span)
    }
    // A row was clicked with these modifiers. Ctrl / Shift are selection clicks: handled here, true returned
    // and the list does nothing else. A plain click returns false (the list does its usual thing) and clears
    // the selection, remembering the row as the anchor of a later Shift+click.
    function clickWith(key, modifiers, ordered) {
        const k = String(key)
        if (!root.allowed) {
            // A Ctrl / Shift click here picks nothing; it is told why (and handled: the list does nothing else).
            if (modifiers & (Qt.ShiftModifier | Qt.ControlModifier)) {
                root.refuse()
                return true
            }
            return false
        }
        if (modifiers & Qt.ShiftModifier) {
            root.selectRange(ordered, k, (modifiers & Qt.ControlModifier) !== 0)
            return true
        }
        if (modifiers & Qt.ControlModifier) {
            // The first Ctrl+click after a plain click takes that row along too, as a file manager does.
            if (root.keys.length === 0 && root.anchorKey !== "" && root.anchorKey !== k)
                root._store([root.anchorKey])
            root.toggle(k)
            return true
        }
        root.clear()
        root.anchorKey = k
        return false
    }
    // The keys still present in the list (an item deleted or filtered out leaves the selection).
    function keepOnly(ordered) {
        const present = {}
        for (const k of (ordered || []))
            present[String(k)] = true
        const kept = root.keys.filter((k) => present[k] === true)
        if (kept.length !== root.keys.length)
            root._store(kept)
    }

    // Esc clears while something is selected (the app's hotkey scope stack, like a dialog's Cancel).
    property int _scope: 0
    onCountChanged: {
        if (root.count > 0 && root._scope === 0 && root.name !== "")
            root._scope = Hotkeys.open({ name: root.name, passive: true, cancel: function () { root.clear() } })
        else if (root.count === 0 && root._scope !== 0) {
            Hotkeys.close(root._scope)
            root._scope = 0
        }
    }
    Component.onDestruction: if (root._scope !== 0) Hotkeys.close(root._scope)
}
