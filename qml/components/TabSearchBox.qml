import QtQuick
import VGRPresenterUI

Item {
    id: root

    property string text: ""
    property string placeholder: qsTr("Search")

    // ---- The seed: the passage the pane is on --------------------------------
    property string seedText: ""
    property bool seedFollows: false
    // The seed line as it currently stands ("" when there is nothing on screen yet,
    // which falls back to the plain hint below).
    readonly property string seedLine: seedFollows ? seedText : ""
    // What the box shows while its text is empty: the passage, else the tab hint.
    readonly property string emptyHint: seedLine !== "" ? seedLine : placeholder

    property var suggestions: null
    // The Scripture reference divider the auto-completed seed ends with (":" if unset).
    readonly property string referenceDivider: {
        const d = String(SettingsService.values["scripture.referenceDivider"] ?? ":")
        return d === "" ? ":" : d
    }
    // A tab whose matches live in the pane (The Table) sets this: Up/Down walk those matches.
    property bool matchesInPane: false
    // Set by the host: (text) => the text with its missing verse filled in, or "".
    property var finishText: null
    signal stepMatch(int delta)
    property bool listMode: false
    signal stepColumn(int delta)
    // Esc: the search is abandoned, not just emptied (see the key's own note).
    signal dismissed()

    signal edited(string text)
    signal accepted(string text)

    // True while the field has the keyboard: the box then OPENS UP (wider than its idle size,
    // over the tabs beside it if it must) so the whole line is visible and the caret can travel
    // along it, instead of showing the clipped tail of a long reference.
    readonly property bool editing: input.activeFocus
    readonly property bool holdsKeyboard: input.focus   // (true also while the window itself is not the active one)
    readonly property int editMinWidth: 380

    readonly property int minWidth: 150
    // The seeded line asks for more room than a tab name does; capped so the tabs
    // keep their row on a narrow dock (the tab bar's own clamp is the harder one).
    readonly property int seedMaxWidth: 330
    implicitWidth: Math.max(minWidth, glass.x + glass.width + 12
                                      + Math.min(Math.max(hint.implicitWidth, input.contentWidth),
                                                 (seedLine !== "" && !editing) ? seedMaxWidth - 38 : 1e9) + 26)
    implicitHeight: 31

    // Re-asks the provider for the current text and applies its inline COMPLETION (a unique
    // sermon title finishing itself). There is no dropdown: the box only finds a place, it
    // never lists matches under itself.
    function refreshSuggestions(paused) {
        if (!root.suggestions || root.text === "")
            return
        const res = root.suggestions(root.text)
        const completion = Array.isArray(res) ? "" : ((res && res.complete) || "")
        // The divider marker is the auto-divider, inserted by its own timer (so typing
        // "12" is not cut into "1: 2" after the first digit); never commit it here.
        if (completion === root.referenceDivider + " ")
            return
        // A CORRECTION: the provider names the proper spelling of what is typed ("1joh" ->
        // "1 John "), and the box takes it as its text.
        const correction = Array.isArray(res) ? "" : ((res && res.replace) || "")
        if (correction !== "" && correction !== root.text && root.text !== "" &&
                !root.lastEditShrank &&
                input.selectionStart === input.text.length && input.selectionEnd === input.text.length) {
            // A SPELLING is put right once the typing pauses: done on every key it rewrote words that were only
            // half typed ("propitiation" became "prophet").
            if (res.freeze === false && paused !== true) {
                spellPause.restart()
                return
            }
            suppressing = true
            const selectTail = Number((res && res.replaceSelect) || 0)
            if (selectTail > 0) {   // a book name filled in for what was typed
                root.bookRaw = root.text
                root.bookName = correction.slice(0, correction.length - selectTail).trim()
            }
            input.text = correction
            input.cursorPosition = input.text.length
            if (selectTail > 0)
                input.select(input.text.length - selectTail, input.text.length)
            suppressing = false
            root.text = input.text
            root.edited(input.text)
            // A finished NAME holds the box against the rest of it still being typed; a corrected spelling mid-word
            // does not (freeze: false) — the next letter belongs on the word.
            if (res.freeze !== false) {
                root.frozenText = input.text
                root.frozenSelTail = selectTail
                freezeTimer.restart()
            }
            return
        }
        if (completion !== "" && completion.trim() !== "" && root.text !== "" &&
                !root.lastEditShrank &&
                input.selectionStart === input.text.length && input.selectionEnd === input.text.length) {
            suppressing = true
            input.text = root.text + completion
            input.cursorPosition = input.text.length
            suppressing = false
            root.text = input.text
            root.edited(input.text)
            root.frozenText = input.text
            root.frozenSelTail = 0
            freezeTimer.restart()
        }
    }
    Timer {
        id: spellPause
        interval: 600
        onTriggered: root.refreshSuggestions(true)
    }
    // TYPING STARTED WITHOUT THE BOX BEING CLICKED: it takes the keyboard and that first key. A letter starts a new
    // search; a digit goes after the passage line, where it names a verse / paragraph (or begins "1 john", a code).
    function startTyping(ch) {
        input.forceActiveFocus()
        root.userCleared = false
        root.seededLine = ""
        root.resetText("")                       // (focused, so the passage line fills in again)
        if (!/^\d$/.test(ch)) {
            input.text = ""
            root.text = ""
            root.putLine = ""
        }
        input.cursorPosition = input.text.length
        input.insert(input.text.length, ch)
        input.textEdited()
    }
    // The freeze guard's state: the completed box content letters are frozen against
    // until a digit or backspace ("" = not frozen). FreeShow's 1.5s timeout applies.
    property string frozenText: ""
    // How many trailing characters of frozenText are a SELECTED suggestion (the chapter digit of
    // "1 John 1"): a letter typed over them is a keystroke for the word before, not a new chapter.
    property int frozenSelTail: 0
    // THE OPERATOR WAS NOT TYPING THAT BOOK: "in the beginning" starts like Isaiah. What they typed and the name it was
    // turned into are kept; a letter the name cannot go on with ("i" + "n"), or a word right after the name
    // ("he " + "that"), gives them their own letters back.
    property string bookRaw: ""
    property string bookName: ""
    function sameStart(name, typed) {
        const squash = (v) => String(v).toLowerCase().replace(/[^a-z0-9]/g, "")
        return squash(name).startsWith(squash(typed))
    }
    Timer {
        id: freezeTimer
        interval: 1500
        onTriggered: { root.frozenText = ""; root.frozenSelTail = 0 }
    }
    // The text the auto-divider was offered for ("" = nothing pending).
    property string autoDividerText: ""
    // Puts the separator in for the text it was offered for. A chapter that can no longer grow
    // a digit is committed at once (the provider says so), so "Matthew 12" shows its colon on
    // the keystroke; a chapter that a further digit could still extend ("Matthew 1" + "2")
    // waits out the pause below so it is not cut into "1: 2".
    // Puts the separator in for the text it was offered for. `onKeystroke` marks the immediate
    // call (the keystroke that finished the chapter): Qt has not yet updated the TextInput's
    // selection inside that handler — it still reports the caret from before the inserted
    // character — so the caret-at-end test is only meaningful for the timer's call.
    function commitAutoDivider(onKeystroke) {
        const marker = root.referenceDivider + " "
        if (root.autoDividerText === "" || root.text !== root.autoDividerText)
            return
        root.autoDividerText = ""
        autoDivider.stop()
        if (!onKeystroke &&
                (input.selectionStart !== input.text.length || input.selectionEnd !== input.text.length))
            return
        suppressing = true
        input.text = root.text + marker
        input.cursorPosition = input.text.length
        suppressing = false
        root.text = input.text
        root.frozenText = ""
        root.frozenSelTail = 0
        root.edited(input.text)
    }
    Timer {
        id: autoDivider
        interval: 350
        onTriggered: root.commitAutoDivider()
    }
    property bool suppressing: false
    // The LAST textEdited was an erasure (Backspace/Delete): do not re-complete\r
    // the text the user is deleting.\r
    property bool lastEditShrank: false
    function resetText(value) {
        root.userCleared = false
        root.frozenText = ""
        root.bookName = ""
        root.lastEditShrank = false
        root.putLine = root.putLineUnder(value)   // (a tab switch back brings its line, with its digits, back)
        root.text = value
        input.text = value
        input.cursorPosition = value.length
        if (value === "" && input.activeFocus)
            root.applySeed()
    }
    // The operator emptied the box themself (Backspace / the X / Esc): the passage line must
    // NOT come back on its own when the pane next moves — that read as "Backspace does not
    // clear it". It fills again when the box is clicked or focused afresh, or the tab changes.
    property bool userCleared: false
    function applySeed() {
        const line = root.seedLine
        if (line === "" || input.text !== "" || root.userCleared)
            return false
        root.frozenText = ""
        root.lastEditShrank = false
        root.seededLine = line
        root.notePutLine(line)
        root.text = line
        input.text = line
        input.cursorPosition = line.length
        return true
    }
    property string seededLine: ""
    // The line that was PUT in the box (the seed, or a passage opened from the other tab) while the operator has only
    // added to its end. Digits added there name a verse / paragraph of it; a letter (or a sermon code) starts a new
    // search, and the line gives way — no × needed first.
    property string putLine: ""
    property var putLines: []   // the last few, so one that comes back with its tab is still known
    function notePutLine(line) {
        root.putLine = line
        root.putLines = [line].concat(root.putLines.filter((l) => l !== line)).slice(0, 8)
    }
    // The put line `value` is, or is with only digits added; "" when it is the operator's own text.
    function putLineUnder(value) {
        let best = ""
        for (const line of root.putLines) {
            if (line.length > best.length && value.startsWith(line) && /^[\d\s-]*$/.test(value.slice(line.length)))
                best = line
        }
        return best
    }
    function showLine(value) {
        root.seededLine = ""
        root.resetText(value)
        root.notePutLine(value)
    }
    function focusInput() { input.forceActiveFocus() }
    // The keyboard is given back (a click elsewhere). The words stay in the box; nothing waiting on a pause rewrites them.
    function releaseInput() {
        spellPause.stop()
        input.focus = false
    }
    onSeedTextChanged: {
        // Read the NEW line from seedText itself (not seedLine, whose binding may still
        // be settling in this handler) and only when the seed still follows the pane.
        const next = root.seedFollows ? root.seedText : ""
        if (next === "")
            return
        if (root.seededLine !== "" && input.text === root.seededLine) {
            root.seededLine = next
            root.resetText(next)
            root.notePutLine(next)
            return
        }
        if (input.text === "" && input.activeFocus)
            root.applySeed()
    }

    // ---- pointer tracking ----------------------------------------------------
    // Pointer exit updates hover state only. Keep keyboard focus and the query so
    // typing continues to go to this field while the pointer is over the results.
    property bool pointerInArea: false
    function updatePointerInArea() {
        if (!visible || !AppCursor.windowHovered) {
            root.pointerInArea = false
            return
        }
        root.pointerInArea = AppCursor.hovered(root)
    }
    Connections {
        target: AppCursor
        function onPointerMoved() { root.updatePointerInArea() }
    }
    // Freshly shown under a stationary pointer (a tab switch back) must recompute
    // at once rather than wait for a move.
    onVisibleChanged: visible ? root.updatePointerInArea() : root.pointerInArea = false
    Text {
        id: hint
        visible: false   // measurement only; the real hint is drawn inside `input`
        text: root.emptyHint
        font: input.font
    }

    IconGlyph {
        id: glass
        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        // The stock magnifier is a 10.5 px glyph; enlarged (with its line kept at 2 px) to sit with the tabs.
        readonly property real enlarge: 1.45
        width: 10.5; height: 10.5
        scale: enlarge
        strokeWidth: 2 / enlarge
        name: "search"
        color: Theme.textPrimary
    }

    TextInput {
        id: input
        objectName: "selfTestSearchInput"   // the harness focuses THIS (forceActiveFocus on the container Item doesn't reach here)
        anchors.left: glass.right
        anchors.leftMargin: 12
        anchors.right: clearButton.visible ? clearButton.left : parent.right
        anchors.rightMargin: clearButton.visible ? 4 : 8
        anchors.verticalCenter: parent.verticalCenter
        color: Theme.textPrimary
        font.family: Theme.fontFamily
        font.pixelSize: 15
        font.weight: Font.DemiBold
        clip: true
        selectByMouse: true
        Component.onCompleted: input.text = root.text
        onTextEdited: {
            // The operator's own text now: the seed must never replace it.
            root.seededLine = ""
            root.userCleared = (text === "")
            if (root.suppressing)
                return   // the autofill's own programmatic write, not a user keystroke
            spellPause.stop()
            if (root.putLine !== "") {
                const tail = text.startsWith(root.putLine) ? text.slice(root.putLine.length) : null
                // The new search inside what was added: a sermon code, else the first letter and the book number
                // (1-3) right before it — a paragraph / verse number typed earlier is left behind ("5john" -> "john").
                const fresh = tail === null ? null
                            : (/\d{2}\s*-\s*\d{4}.*$/.exec(tail) || /(?:[123]\s*)?[A-Za-z].*$/.exec(tail))
                if (tail === null) {
                    root.putLine = ""   // edited inside the line: it is the operator's text now
                } else if (fresh !== null) {
                    suppressing = true
                    input.text = fresh[0]
                    input.cursorPosition = input.text.length
                    suppressing = false
                    text = input.text
                    root.putLine = ""
                    root.text = ""
                    root.frozenText = ""
                    root.frozenSelTail = 0
                }
            }
            if (root.bookName !== "") {
                const after = root.bookName + " "
                const letter = text.startsWith(after) ? text.slice(after.length) : ""
                // Right after "Book " — or, once the freeze has run out, straight over the selected "1:1" with a letter
                // the name cannot go on with.
                const overFill = root.frozenText === "" && root.text.startsWith(after) && /1\D1$/.test(root.text)
                                 && !root.sameStart(root.bookName, root.bookRaw + letter)
                if (/^[A-Za-z]$/.test(letter) && (root.text === after || overFill)) {
                    suppressing = true
                    input.text = root.bookRaw + (overFill ? "" : " ") + letter
                    input.cursorPosition = input.text.length
                    suppressing = false
                    text = input.text
                    root.text = ""
                    root.bookName = ""
                } else if (!text.startsWith(root.bookName)) {
                    root.bookName = ""
                }
            }
            // Grew = a character was ADDED (typing); shrank = erased. root.text still
            // holds the pre-edit content here (it is assigned below).
            const grew = text.length > root.text.length
            root.lastEditShrank = !grew
            // Backspace on the trailing space of a seeded "Book chapter: " reference
            // removes the configured divider and space together so the separator is easy to edit.
            const separator = root.referenceDivider + " "
            if (!grew && root.text.endsWith(separator) && text === root.text.slice(0, -1)) {
                suppressing = true
                input.text = root.text.slice(0, -separator.length)
                input.cursorPosition = input.text.length
                suppressing = false
                text = input.text
                root.text = text
                root.edited(text)
                Qt.callLater(root.refreshSuggestions)
                return
            }
            // The committed completion ends with a space ("esther "), so the user's
            // own space keystroke would make two — swallow a double space here.
            if (text.endsWith("  ")) {
                suppressing = true
                input.text = text.slice(0, -1)
                input.cursorPosition = input.text.length
                suppressing = false
                text = input.text
            }
            if (root.frozenText !== "") {
                // A letter typed over the selected chapter digit ("1 John 1" + "n") is the next
                // letter of the book, not a replacement chapter: it is dropped like any other
                // letter typed against a fresh completion.
                const tail = root.frozenSelTail
                const base = root.frozenText.slice(0, root.frozenText.length - tail)
                const extra = (tail > 0 && text.startsWith(base)) ? text.slice(base.length) : null
                const letterOverTail = extra !== null && /^[A-Za-z]+$/.test(extra)
                if (letterOverTail && root.bookName !== "" && !root.sameStart(root.bookName, root.bookRaw + extra)) {
                    suppressing = true
                    input.text = root.bookRaw + extra
                    input.cursorPosition = input.text.length
                    suppressing = false
                    text = input.text
                    root.frozenText = ""
                    root.frozenSelTail = 0
                    root.bookName = ""
                    root.lastEditShrank = false
                } else if (letterOverTail && root.bookName !== "") {
                    root.bookRaw += extra   // the name being typed through
                    suppressing = true
                    input.text = root.frozenText
                    input.cursorPosition = input.text.length
                    input.select(input.text.length - tail, input.text.length)
                    suppressing = false
                    return
                } else if (!letterOverTail && (/\d$/.test(text) || text.length < root.frozenText.length)) {
                    root.frozenText = ""
                    root.frozenSelTail = 0
                } else {
                    suppressing = true
                    input.text = root.frozenText
                    input.cursorPosition = input.text.length
                    if (tail > 0)
                        input.select(input.text.length - tail, input.text.length)
                    suppressing = false
                    return
                }
            }
            root.text = text
            root.edited(text)
            // AUTO-DIVIDER (FreeShow's ": "): once the typed book + chapter is valid, the
            // configured divider is offered. It is committed only after a short pause, so a
            // chapter like "12" is typed whole instead of becoming "1: 2" after the first digit.
            if (grew && root.suggestions) {
                const res = root.suggestions(text)
                const marker = root.referenceDivider + " "
                if (!Array.isArray(res) && res && res.complete === marker) {
                    root.autoDividerText = text
                    if (res.dividerNow === true)
                        root.commitAutoDivider(true)
                    else
                        autoDivider.restart()
                } else {
                    autoDivider.stop()
                }
            } else {
                autoDivider.stop()
            }
            Qt.callLater(root.refreshSuggestions)
        }
        Keys.onUpPressed: (k) => {
            if (root.matchesInPane) {
                // (the walk lives in the pane; the caret must not jump to the ends)
                k.accepted = true
                root.stepMatch(-1)
            }
        }
        Keys.onDownPressed: (k) => {
            if (root.matchesInPane) {
                k.accepted = true
                root.stepMatch(1)
            }
        }
        // The caret keys belong to the text. While the result list is up they hand over to
        // its columns ONLY once the caret has nowhere left to go in that direction (empty
        // box, or already at that end) — never while there is text to move through, which
        // is what made the box feel frozen to the keyboard.
        Keys.onLeftPressed: (k) => {
            if (root.listMode && input.selectionStart === input.selectionEnd
                    && input.cursorPosition === 0) {
                k.accepted = true
                root.stepColumn(-1)
            } else {
                k.accepted = false   // the input moves the caret / collapses the selection
            }
        }
        Keys.onRightPressed: (k) => {
            if (root.listMode && input.selectionStart === input.selectionEnd
                    && input.cursorPosition === input.text.length) {
                k.accepted = true
                root.stepColumn(1)
            } else {
                k.accepted = false
            }
        }
        Keys.onReturnPressed: (k) => {
            k.accepted = true
            // A chapter with no verse is finished first ("1 John 1" -> "1 John 1:1", and the pane
            // lands on it); the next Enter is then the pick.
            const filled = root.finishText ? root.finishText(root.text) : ""
            if (filled !== "" && filled !== root.text) {
                suppressing = true
                input.text = filled
                input.cursorPosition = input.text.length
                suppressing = false
                root.userCleared = false
                root.text = input.text
                root.frozenText = ""
                root.frozenSelTail = 0
                root.edited(input.text)
                return
            }
            // Plain Enter: the box's own text is the pick (see `accepted`).
            root.accepted(root.text)
        }
        Keys.onEscapePressed: (k) => {
            k.accepted = true
            root.dismissed()
            input.clear()
            root.userCleared = true
            root.frozenText = ""
            root.lastEditShrank = false
            root.text = ""
            root.edited("")
        }
        onActiveFocusChanged: {
            if (!activeFocus)
                return
            root.userCleared = false   // a fresh focus fills the passage line as it always did
            root.applySeed()
            root.refreshSuggestions()
        }

        Text {
            visible: input.text.length === 0
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.rightMargin: seedLine !== "" ? 8 : 0
            text: root.emptyHint
            color: seedLine !== "" ? Theme.textSecondary : Theme.textPrimary
            font: input.font
            textFormat: Text.PlainText
            elide: seedLine !== "" ? Text.ElideRight : Text.ElideNone
            clip: seedLine !== ""
        }
    }

    MouseArea {
        id: boxClick
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.IBeamCursor
        onClicked: {
            input.forceActiveFocus()
            root.applySeed()
        }
        z: -1
    }

    // Clear.
    Rectangle {
        id: clearButton
        visible: input.text.length > 0
        anchors.right: parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        width: 18; height: 18; radius: 9
        color: clearArea.pressed ? Theme.hoverBg : "transparent"
        IconGlyph {
            anchors.centerIn: parent
            name: "close"
            color: Theme.textSecondary
            width: 9; height: 9
        }
        MouseArea {
            id: clearArea
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: { input.clear(); root.userCleared = true; root.frozenText = ""; root.lastEditShrank = false; root.text = ""; root.edited(""); input.forceActiveFocus() }
        }
    }

    // The tab bar's red underline, the same as the selected tab's.
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 2
        radius: 1
        color: Theme.accent
    }
}