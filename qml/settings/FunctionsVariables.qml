pragma Singleton
import QtQuick
import VGRPresenterUI

// The Functions pane's VARIABLES — a name, the text it holds, and whether it is switched ON (the reference's
// Functions · Variables page, in our own vocabulary).
//
// ONE OWNER OF THE LIST. The pane binds to `items`; every edit goes through a function here, and the whole list is
// written back as one JSON array under the engine's `session.functionsVariables` — a session key like the last
// show or the quick-search picks, so nothing has to be invented as a user-facing setting. The write is debounced:
// typing a sentence is one write, not one per keystroke.
//
// The four seeds are the reference page's own — a service sheet reading a Bible passage, a sermon title, a
// service name and a speaker. They are only the starting list: New variable appends more, a name is edited in
// place, and a variable that is switched off keeps its text for later.
Item {
    id: root

    // [{ id, name, text, enabled, kind }] in the order the page draws them. `kind` is "text" (the
    // words are typed here) or "list" (the words are DERIVED from the entries pushed into it — today's
    // History — which live in ListVariableService, under this same id; a list row's `text` stays empty).
    property var items: []
    readonly property int count: root.items.length
    // Bumped when a row's text changes IN PLACE (see change): the list keeps its
    // identity so the page's rows survive, and everything that READS a variable
    // (the metadata palette, the canvas's token resolution) binds this to re-read.
    property int revision: 0

    Component.onCompleted: root.load()

    // 400 ms after the last edit — a typed word is one write.
    Timer {
        id: saveTimer
        interval: 400
        onTriggered: root.save()
    }

    // ---- reading and writing the stored list ---------------------------------
    function load() {
        const raw = String(SettingsService.values["session.functionsVariables"] ?? "")
        const stored = []
        // An EMPTY stored list is a real answer (the user removed them all) — only a missing key seeds.
        const had = raw !== ""
        if (had) {
            try {
                const parsed = JSON.parse(raw)
                if (Array.isArray(parsed)) {
                    for (const v of parsed) {
                        if (!v || typeof v.name !== "string")
                            continue
                        stored.push({ id: String(v.id ?? ""), name: v.name, text: String(v.text ?? ""),
                                      enabled: v.enabled !== false,
                                      kind: v.kind === "list" ? "list" : "text" })
                    }
                }
            } catch (e) {
                console.warn("FunctionsVariables: saved variables could not be read, starting from the seeds — " + e)
            }
        }
        root.items = had ? stored : root.seeds()
        // A list saved without ids (hand-edited JSON, an older file) still has to key its rows.
        for (const v of root.items)
            if (v.id === "")
                v.id = root.newId()
    }

    function seeds() {
        return [
            { id: root.newId(), name: qsTr("Bible Verse Read"), text: "", enabled: true, kind: "text" },
            { id: root.newId(), name: qsTr("Sermon Title"),     text: "", enabled: true, kind: "text" },
            { id: root.newId(), name: qsTr("Service"),          text: "", enabled: false, kind: "text" },
            { id: root.newId(), name: qsTr("Speaker"),          text: "", enabled: true, kind: "text" }
        ]
    }

    function save() {
        SettingsService.setValue("session.functionsVariables", JSON.stringify(root.items))
    }

    function touch() {
        saveTimer.restart()
    }

    // ---- the edits -----------------------------------------------------------
    function newId() {
        return "v" + Date.now().toString(36) + Math.floor(Math.random() * 1296).toString(36)
    }

    function indexOf(id) {
        for (let i = 0; i < root.items.length; ++i)
            if (root.items[i].id === id)
                return i
        return -1
    }

    // Appends a variable and answers its id, so the page can focus the new row. `kind` "list" makes a
    // list variable (filled by pushing History into it); anything else is a plain text variable.
    function add(name, kind) {
        const list = root.items.slice()
        const typed = String(name ?? "").trim()
        const isList = kind === "list"
        list.push({ id: root.newId(),
                    name: typed !== "" ? typed : (isList ? qsTr("List %1") : qsTr("Variable %1")).arg(list.length + 1),
                    text: "", enabled: true, kind: isList ? "list" : "text" })
        root.items = list
        root.touch()
        return list[list.length - 1].id
    }

    function remove(id) {
        const at = root.indexOf(id)
        if (at < 0)
            return
        const list = root.items.slice()
        const gone = list.splice(at, 1)[0]
        root.items = list
        root.touch()
        // A list variable's entries went with it: its store forgets the id.
        if (gone && gone.kind === "list")
            ListVariableService.removeList(gone.id)
    }

    // Is this variable a list (filled by pushing History into it)?
    function isList(variable) {
        return !!variable && variable.kind === "list"
    }

    // Has this variable no value yet? A text variable nobody typed into, a list nothing was pushed to.
    function isEmpty(variable) {
        if (!variable)
            return true
        return variable.kind === "list" ? ListVariableService.entryCount(String(variable.id)) === 0
                                       : String(variable.text ?? "").trim() === ""
    }

    // A text variable becomes a list variable (filled by pushing History into it).
    // A text variable that HOLDS words is converted only when `replaceWords` is true (the caller asked the
    // reader first) — its typed words are then dropped for the pushed entries.
    function makeList(id, replaceWords) {
        const at = root.indexOf(id)
        if (at < 0 || root.items[at].kind === "list")
            return
        if (!root.isEmpty(root.items[at]) && replaceWords !== true)
            return
        const list = root.items.slice()
        list[at] = Object.assign({}, list[at], { kind: "list", text: "" })
        root.items = list
        root.revision++
        root.touch()
    }

    // The words a variable draws right now: its typed text, or — for a list — its entries that are on.
    function textOf(variable) {
        if (!variable)
            return ""
        return variable.kind === "list" ? ListVariableService.textFor(String(variable.id)) : String(variable.text ?? "")
    }

    function setName(id, name) { root.change(id, "name", String(name)) }
    function setText(id, text) { root.change(id, "text", String(text)) }
    function setEnabled(id, on) { root.change(id, "enabled", on === true) }

    // One property, one NEW list: QML only re-reads a JS array it is handed anew.
    //
    // EXCEPT FOR THE TYPED TEXT. A new list re-creates every row delegate, and the
    // TextInput being typed into is destroyed with them — the value field lost
    // focus after ONE letter and had to be clicked again for the next. Words are
    // therefore written in place (the row's own modelData object is the one the
    // TextInput shows) and `revision` tells the readers to look again.
    function change(id, key, value) {
        const at = root.indexOf(id)
        if (at < 0)
            return
        if (key === "text") {
            if (root.items[at].kind === "list")
                return   // a list's words are its entries', never typed
            const item = root.items[at]
            if (String(item.text ?? "") === String(value ?? ""))
                return
            item.text = String(value ?? "")
            root.revision++
            root.touch()
            return
        }
        const list = root.items.slice()
        const next = Object.assign({}, list[at])
        next[key] = value
        list[at] = next
        root.items = list
        root.touch()
    }
}
