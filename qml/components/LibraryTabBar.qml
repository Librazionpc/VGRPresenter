import QtQuick
import VGRPresenterUI

Rectangle {
    id: root
    objectName: "selfTestLibraryTabBar"

    property int currentTab: 0
    readonly property var tabs: [
        { label: "Shows",     icon: "shows",    pane: "shows" },
        { label: "Media",     icon: "media",    pane: "media" },
        { label: "Overlays",  icon: "overlay",  pane: "overlays" },
        { label: "Templates", icon: "template", pane: "templates" },
        { label: "Scripture", icon: "bible",    pane: "scripture" },
        { label: "The Table", icon: "book",     pane: "table" },
        { label: "Functions", icon: "wrench",   pane: "functions" }
    ]
    readonly property string currentPane: tabs[currentTab].pane

    // ---- Search, tied to the active tab ------------------------------------------------
    property var searches: ({})
    // The Functions pane has no search of its own yet.
    readonly property bool canSearch: currentPane !== "functions"
    function setSearchFor(pane, text) {
        if (pane === "")
            return
        const next = Object.assign({}, root.searches)
        next[pane] = text
        root.searches = next
    }
    function setSearch(text) {
        root.setSearchFor(root.currentPane, text)
    }

    // ---- The typing beat, in ONE place ---------------------------------------
    property string pendingSearch: ""
    property string pendingPane: ""
    function delayedSearch(value) {
        root.pendingSearch = value
        root.pendingPane = root.currentPane
        filterDebounce.restart()
    }
    function flushSearch() {
        if (!filterDebounce.running && root.pendingPane === "")
            return
        filterDebounce.stop()
        const pane = root.pendingPane
        const text = root.pendingSearch
        root.pendingSearch = ""
        root.pendingPane = ""
        root.setSearchFor(pane, text)
    }
    Timer {
        id: filterDebounce
        interval: 150
        onTriggered: root.flushSearch()
    }

    // ---- Live autocomplete (Scripture / The Table) -------------------------------------
    property var suggesters: ({})
    function registerSuggester(pane, item) {
        const next = Object.assign({}, root.suggesters)
        next[pane] = item
        root.suggesters = next
    }
    readonly property var suggestions: (text) => {
        const s = root.suggesters[root.currentPane]
        if (!root.canSearch || !s || !s.paneSuggestions)
            return { rows: [], complete: "" }
        const res = s.paneSuggestions(text)
        return Array.isArray(res) ? { rows: res, complete: "" } : res
    }

    // ---- What the box STARTS with --------------------------------------------
    readonly property string searchSeed: {
        const s = root.suggesters[root.currentPane]
        if (!canSearch || !s || !s.paneSearchSeed)
            return ""
        return String(s.paneSearchSeed() || "")
    }

    // ---- SCRIPTURE <-> THE TABLE: one tab's search answers for the other ----------
    // A preacher moves from a sermon to a verse (and back) in one breath: what is typed in either box that can only
    // be — or may also be — the other tab's is offered as a line in the pane (ReferencePane.crossHit). Nothing switches
    // by itself. Taking the line opens the other tab ON the passage; the next Enter there puts it on screen.
    // (Shows are not offered: a show can be named anything.)
    readonly property var crossHit: {
        const pane = root.currentPane
        const text = String(root.searches[pane] ?? "")
        if (pane === "table")
            return root.bibleHit(text)
        if (pane === "scripture")
            return root.sermonHit(text)
        return null
    }
    Binding {
        target: root.suggesters.table ?? null
        when: !!root.suggesters.table
        property: "crossHit"
        value: root.currentPane === "table" ? root.crossHit : null
    }
    Binding {
        target: root.suggesters.scripture ?? null
        when: !!root.suggesters.scripture
        property: "crossHit"
        value: root.currentPane === "scripture" ? root.crossHit : null
    }
    Binding {
        target: root.suggesters.table ?? null
        when: !!root.suggesters.table
        property: "bibleBooks"
        value: root.suggesters.scripture ? root.suggesters.scripture.books : []
    }

    function squashName(v) { return String(v).toLowerCase().replace(/[^a-z0-9]/g, "") }
    readonly property var bookShortForms: ({ "jn": "john", "1jn": "1john", "2jn": "2john", "3jn": "3john",
                                             "mt": "matthew", "mk": "mark", "lk": "luke", "rm": "romans" })
    // A Bible passage in what is typed in The Table: "mark", "mark 4", "mark 4 35", "1 cor 13:4-7". A name alone must
    // be a whole book name; with a chapter, an unambiguous beginning will do. No colon needed.
    function bibleHit(text) {
        const pane = root.suggesters.scripture
        const books = pane ? pane.books : []
        if (!books || books.length === 0)
            return null
        const divider = String(SettingsService.values["scripture.referenceDivider"] ?? ":").trim()
        let typed = String(text).toLowerCase()
        if (divider !== "")
            typed = typed.split(divider.toLowerCase()).join(" ")
        typed = typed.replace(/[:.,]/g, " ").replace(/\s*-\s*/g, "-").replace(/\s+/g, " ").trim()
        const m = /^((?:[1-3] ?)?[a-z]+(?: [a-z]+)*?)(?: ?(\d{1,3})(?: (\d{1,3})(?:-(\d{1,3})?)?)?)?$/.exec(typed)
        if (!m)
            return null
        let name = root.squashName(m[1])
        name = root.bookShortForms[name] ?? name
        const chapter = Number(m[2] || 0)
        let book = books.find((b) => root.squashName(b.name) === name)
                   || (name === "psalm" ? books.find((b) => root.squashName(b.name) === "psalms") : undefined)
        if (!book && chapter > 0 && name.length >= 2) {
            const starting = books.filter((b) => root.squashName(b.name).indexOf(name) === 0)
            if (starting.length === 1)
                book = starting[0]
        }
        if (!book)
            return null
        const base = { tab: "scripture", badge: qsTr("SCRIPTURE"), strong: chapter > 0, valid: true }
        const at = book.chapters.indexOf(chapter > 0 ? chapter : book.chapters[0])
        if (at < 0)
            return Object.assign(base, { valid: false, label: qsTr("%1 has no chapter %2").arg(book.name).arg(chapter) })
        const verse = Number(m[3] || 0)
        const verses = (book.verseCounts && book.verseCounts.length === book.chapters.length)
                       ? Number(book.verseCounts[at]) : 0
        if (verse > 0 && verses > 0 && verse > verses)
            return Object.assign(base, { valid: false,
                label: qsTr("%1 %2 has %3 verses").arg(book.name).arg(chapter).arg(verses) })
        const d = divider === "" ? " " : divider
        const first = verse > 0 ? verse : 1
        const last = Number(m[4] || 0) > first ? Number(m[4]) : first
        const full = book.name + " " + book.chapters[at] + d + first + (last > first ? "-" + last : "")
        return Object.assign(base, {
            label: chapter <= 0 ? book.name : (verse > 0 ? full : book.name + " " + chapter),
            boxText: full,
            ref: { bookId: book.id, chapter: book.chapters[at], verseStart: first, verseEnd: last }
        })
    }
    // A sermon in what is typed in Scripture: its code ("47-1100X", "65-1212 34"), or words that are no Bible book and
    // that sermon titles have.
    function sermonHit(text) {
        const table = root.suggesters.table
        const scripture = root.suggesters.scripture
        const books = table ? table.books : []
        if (!books || books.length === 0)
            return null
        const typed = String(text).toLowerCase().replace(/\s+/g, " ").trim()
        // A BOOK'S NAME THAT SERMON TITLES CARRY TOO ("revelation", "mark"): Scripture keeps Enter, the sermons are
        // offered below. (The box itself finishes a name into "Revelation 1:1", so that reads as the name as well.)
        const passage = typed === "" ? null : root.bibleHit(typed)
        if (passage !== null && passage.valid && passage.ref.verseStart === 1 && passage.ref.verseEnd === 1
                && passage.ref.chapter === 1
                && (!passage.strong || typed.replace(/[^a-z0-9]/g, "") === root.squashName(passage.boxText))) {
            const book = scripture.books.find((b) => b.id === passage.ref.bookId)
            const word = String(book ? book.name : "").toLowerCase()
            const asWord = new RegExp("\\b" + word + "\\b")
            let count = 0
            for (const b of books)
                for (const cite of (b.chapterTitles || []))
                    if (asWord.test(String(cite).toLowerCase()))
                        ++count
            if (word === "" || count === 0)
                return null
            return { tab: "table", badge: qsTr("THE TABLE"), strong: false, valid: true, query: word,
                     label: (count === 1 ? qsTr("1 sermon with “%1”") : qsTr("%2 sermons with “%1”")).arg(word).arg(count) }
        }
        const m = /^(\d{2}) ?- ?(\d{4}) ?([a-z])?(?:[ :,.]+(\d{1,4}))?$/.exec(typed)
        const code = m ? m[1] + "-" + m[2] + (m[3] || "") : ""
        const words = !m && typed.length >= 4 && /^[a-z][a-z' ]*$/.test(typed)
        if (!m && !words)
            return null
        if (words) {
            const s = root.squashName(typed)
            if (root.bibleHit(typed) !== null
                    || (scripture && scripture.books.some((b) => root.squashName(b.name).indexOf(s) === 0)))
                return null
        }
        let exact = [], starting = []
        for (const b of books) {
            const titles = b.chapterTitles || []
            for (let i = 0; i < b.chapters.length; ++i) {
                const cite = String(titles[i] || "")
                if (cite === "")
                    continue
                if (words) {
                    if (cite.toLowerCase().indexOf(typed) >= 0)
                        starting.push(table.citeRow(b, i, cite))
                    continue
                }
                const row = table.citeRow(b, i, cite)
                const have = row.trailing.toLowerCase()
                if (have === code)
                    exact.push(row)
                else if (have.indexOf(code) === 0)
                    starting.push(row)
            }
        }
        const found = exact.length > 0 ? exact : starting
        if (found.length === 0)
            return null
        const base = { tab: "table", badge: qsTr("THE TABLE"), strong: true, valid: true }
        if (found.length > 1)
            return Object.assign(base, { query: typed,
                label: qsTr("%1 sermons with “%2”").arg(found.length).arg(typed) })
        const row = found[0]
        const para = m ? Number(m[4] || 0) : 0
        const ref = Object.assign({}, row.ref, { verseStart: para > 0 ? para : 1, verseEnd: para > 0 ? para : 1 })
        return Object.assign(base, { ref: ref, keepPlace: para === 0, label: row.cite + (para > 0 ? " · ¶" + para : ""),
                                     boxText: row.cite + (para > 0 ? " " + para : "") })
    }
    // Takes the line: the tab typed in goes back to where it was before the typing, the other opens on the passage with
    // the keyboard still in the box, so the next Enter puts it on screen.
    function openCross(hit) {
        if (!hit || hit.valid === false)
            return
        const from = root.currentPane
        const source = root.suggesters[from]
        const target = root.suggesters[hit.tab]
        const index = root.tabs.findIndex((t) => t.pane === hit.tab)
        if (!source || !target || index < 0)
            return
        EngineBridge.log("info", "CrossSearch", from + " -> " + hit.tab + ": " + hit.label)
        root.flushSearch()
        source.endSearch()
        root.setSearchFor(from, "")
        root.setSearchFor(hit.tab, "")
        root.currentTab = index
        target.clearCitationMatches()
        if (hit.ref) {
            // (A sermon named without a paragraph, and already open there: its place is left where it was.)
            const there = hit.keepPlace === true && !!target.book && target.book.id === hit.ref.bookId
                          && target.chapterNumber === hit.ref.chapter && target.selected.length > 0
            if (!there)
                target.goTo(hit.ref)
            target.noteSermonUsed(hit.ref.bookId, hit.ref.chapter)
        }
        // (After the box's own tab-change work, queued by the line above.)
        Qt.callLater(function () {
            searchBox.showLine(hit.ref ? hit.boxText : hit.query)
            if (!hit.ref) {
                target.beginSearch()
                target.paneSuggestions(hit.query)
                root.setSearchFor(hit.tab, hit.query)
            }
        })
    }

    // ---- QUICK SEARCH FOR WORDS THE TAB DOES NOT ANSWER --------------------------
    // Words (no numbers: those are references and sermon codes) go to the app-wide search, already typed there:
    //   * after a short pause, when neither tab has anything for them — a word of four letters or more, or a phrase;
    //   * on Enter, whenever nothing is picked: no row highlighted, no line taking the key. (Enter used to send
    //     whatever the pane still had selected.)
    signal quickSearchRequested(string query)
    function quickQuery(onEnter) {
        const pane = root.currentPane
        if (pane !== "scripture" && pane !== "table")
            return ""
        const s = root.suggesters[pane]
        const text = searchBox.text.trim()
        if (!s || !s.adapter || text === "" || String(root.searches[pane] ?? "").trim() !== text)
            return ""
        if (!/^[A-Za-z][A-Za-z'’\s,.;:!?-]*$/.test(text) || s.searching
                || s.adapter.resolve(text, s.sourceId).bookId !== undefined)
            return ""
        const letters = text.replace(/[^A-Za-z]/g, "").length
        if (onEnter)
            return s.matchCursor < 0 && letters >= 2 ? text : ""
        const words = text.split(/\s+/)
        if (letters < (words.length > 1 ? 3 : 4) || words[words.length - 1].length < 2)
            return ""
        if (s.citationMatches.length > 0 || root.crossHit !== null || root.bibleHit(text) !== null)
            return ""
        if (pane === "scripture"
                && s.books.some((b) => root.squashName(b.name).indexOf(root.squashName(text)) === 0))
            return ""   // a book's name still being typed ("song of")
        return text
    }
    function handToQuickSearch(query) {
        const s = root.suggesters[root.currentPane]
        EngineBridge.log("info", "CrossSearch", root.currentPane + " words -> quick search")
        quickPause.stop()
        root.flushSearch()
        if (s && s.endSearch)
            s.endSearch()   // the tab goes back to where it was before the typing
        root.setSearchFor(root.currentPane, "")
        searchBox.userCleared = true
        searchBox.resetText("")
        searchBox.userCleared = true
        root.quickSearchRequested(query)
    }
    Timer {
        id: quickPause
        interval: 900
        onTriggered: {
            root.flushSearch()
            const query = searchBox.editing ? root.quickQuery(false) : ""
            if (query !== "")
                root.handToQuickSearch(query)
        }
    }

    // ---- TYPING WITHOUT CLICKING A SEARCH BOX ------------------------------------
    // The preacher has moved on and nothing was clicked: just type. In Scripture and The Table the keys go into the
    // tab's own search (references, the other tab's line, then quick search); on any other tab straight to quick
    // search. A field that is being typed in keeps its keys: these only fire when nothing wants them.
    property bool typeAnywhere: false   // the host: the Preview screen, with nothing open over it
    function typedAnywhere(ch) {
        EngineBridge.log("info", "CrossSearch", "typing with no field open, tab " + root.currentPane)
        if (root.currentPane === "scripture" || root.currentPane === "table")
            searchBox.startTyping(ch)
        else
            root.quickSearchRequested(ch)
    }
    Repeater {
        model: "abcdefghijklmnopqrstuvwxyz0123456789".split("")
        delegate: Item {
            id: typeKey
            required property string modelData
            Shortcut {
                sequence: typeKey.modelData.toUpperCase()
                enabled: root.typeAnywhere && root.visible
                onActivated: root.typedAnywhere(typeKey.modelData)
            }
            Shortcut {
                sequence: /\d/.test(typeKey.modelData) ? "Num+" + typeKey.modelData
                                                       : "Shift+" + typeKey.modelData.toUpperCase()
                enabled: root.typeAnywhere && root.visible
                onActivated: root.typedAnywhere(/\d/.test(typeKey.modelData) ? typeKey.modelData
                                                                           : typeKey.modelData.toUpperCase())
            }
        }
    }

    // ---- CLICKING ELSEWHERE LEAVES THE SEARCH BOX --------------------------------
    // Most of the screen takes no keyboard focus when clicked, so the box held on to it. A press outside it hands the
    // keyboard back; the pane's own keys (arrows, Enter) then work on what is picked there.
    Connections {
        target: AppCursor
        function onPressedAt(pos) {
            if (!searchBox.holdsKeyboard)
                return
            const p = searchBox.mapFromItem(null, pos.x, pos.y)
            if (searchBox.visible && p.x >= 0 && p.y >= 0 && p.x <= searchBox.width && p.y <= searchBox.height)
                return
            quickPause.stop()
            root.flushSearch()
            searchBox.releaseInput()
        }
    }

    color: "transparent"

    TabSearchBox {
        id: searchBox
        objectName: "selfTestSearchBox"
        visible: root.canSearch
        anchors.right: parent.right
        anchors.top: parent.top
        height: parent.height
        // At rest it keeps to the room the tabs leave; focused it opens up (see
        // TabSearchBox.editing) to its full line, over the tabs if it has to.
        z: searchBox.editing ? 10 : 0
        // (coming back to this box with something already in it shows its results again, before another key is pressed)
        onEditingChanged: {
            const s = root.suggesters[root.currentPane]
            if (searchBox.editing && s && s.searching && String(root.searches[root.currentPane] ?? "").trim() !== "")
                s.cancelSearch()
        }
        width: {
            const idle = Math.max(100, Math.min(searchBox.implicitWidth, root.width - tabsRow.childrenRect.width - 16))
            if (!searchBox.editing)
                return idle
            return Math.max(idle, Math.min(Math.max(searchBox.implicitWidth, searchBox.editMinWidth), root.width - 16))
        }
        Behavior on width { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
        placeholder: qsTr("Search %1").arg(root.tabs[root.currentTab].label)
        // The passage the pane is on, ready to take a paragraph/verse number.
        seedText: root.searchSeed
        // It follows the pane (open another chapter, step a passage) until the
        // operator makes it their own query by typing in it.
        seedFollows: !root.searches[root.currentPane]
        function pushStored() {
            // The box is the source of truth while an edit of it is still waiting for its beat to
            // be stored: pushing the OLDER stored text back then wiped what had just been typed.
            if (filterDebounce.running || root.pendingPane !== "")
                return
            const want = root.searches[root.currentPane] !== undefined ? root.searches[root.currentPane] : ""
            if (searchBox.text !== want)
                searchBox.resetText(want)
        }
        Component.onCompleted: pushStored()
        Connections {
            target: root
            // (Qualified: a Connections handler's unqualified lookup skips intermediate
            // objects, so a bare pushStored() here threw "pushStored is not defined".)
            function onSearchesChanged() { searchBox.pushStored() }
        }
        Connections {
            target: root
            function onCurrentPaneChanged() {
                quickPause.stop()
                root.flushSearch()
                searchBox.userCleared = false   // another tab: its passage line may fill again
                searchBox.pushStored()
                Qt.callLater(function () {
                    if (searchBox.text === "")
                        searchBox.applySeed()
                })
            }
        }
        onEdited: (value) => {
            const s = root.suggesters[root.currentPane]
            // THE LIST FOLLOWS THE BOX BEING TYPED IN: the pane's own word search steps aside (it keeps its words).
            if (s && s.searching)
                s.cancelSearch()
            // The place to come back to on Esc is taken BEFORE the typing jumps the
            // pane (see ReferencePane::beginSearch).
            if (s && s.beginSearch)
                s.beginSearch()
            if (s && s.jumpToTyped)
                s.jumpToTyped(value)
            root.delayedSearch(value)
            quickPause.restart()
        }
        // Esc leaves the search: the pane returns to the place the typing started
        // from, and the tab's stored query is cleared with it.
        onDismissed: {
            quickPause.stop()
            const s = root.suggesters[root.currentPane]
            root.flushSearch()
            root.setSearchFor(root.currentPane, "")
            if (s && s.endSearch)
                s.endSearch()
        }
        onAccepted: (value) => {
            root.flushSearch()
            const s = root.suggesters[root.currentPane]
            // The other tab's line has the key (a line that cannot be opened keeps it too: a mistyped "mark 40"
            // must not put whatever this tab had selected on screen).
            if (s && s.crossActive === true) {
                root.openCross(root.crossHit)
                return
            }
            // (Words with nothing picked: the app-wide search, at once — never the pane's old selection.)
            const words = root.quickQuery(true)
            if (words !== "") {
                root.handToQuickSearch(words)
                return
            }
            quickPause.stop()
            if (s && s.matchCursor >= 0 && s.takeMatch) {
                const cite = String(s.takeMatch() || "")
                if (cite !== "")
                    return
            }
            if (s && s.playPicked) {
                s.playPicked()
                const picked = s.selected !== undefined && s.selected !== null
                               && s.selected.length > 0
                if (picked && s.searchReturn !== undefined && s.searchReturn !== null) {
                    root.setSearchFor(root.currentPane, "")
                    searchBox.resetText("")
                }
            }
        }
        Connections {
            target: root.suggesters[root.currentPane] !== undefined ? root.suggesters[root.currentPane] : null
            ignoreUnknownSignals: true
            function onMatchTaken() {
                root.flushSearch()
                root.setSearchFor(root.currentPane, "")
            }
            function onCrossChosen() {
                root.openCross(root.crossHit)
                searchBox.focusInput()
            }
        }
        // The search box's Up/Down over the in-pane result list (The Table).
        onStepMatch: (delta) => {
            const s = root.suggesters[root.currentPane]
            if (s && s.stepInColumn)
                s.stepInColumn(delta)
            else if (s && s.stepMatch)
                s.stepMatch(delta)
        }
        // ... and its Left/Right across the pane's columns while that list is up.
        onStepColumn: (delta) => {
            const s = root.suggesters[root.currentPane]
            if (s && s.stepColumn)
                s.stepColumn(delta)
        }
        // The pane says whether its result list is showing; the box hands the arrows
        // over to the search the moment it is (and gives the caret back when it is not).
        listMode: {
            const s = root.suggesters[root.currentPane]
            return !!(s && s.searchMode)
        }
        // Enter on a chapter with no verse fills the verse in (Scripture).
        finishText: (text) => {
            const s = root.suggesters[root.currentPane]
            return (s && s.completeReference) ? String(s.completeReference(text) || "") : ""
        }
        // The active tab's live reference suggestions (null on plain-filter tabs).
        suggestions: root.suggestions
        // The Table's matches render IN THE PANE (matchesList): Up/Down walk them.
        // (and Scripture's while the other tab's line is up: Down reaches it)
        matchesInPane: root.currentPane === "table"
                       || (root.currentPane === "scripture" && root.crossHit !== null)
    }

    Flow {
        id: tabsRow
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: 8
        spacing: 10   // room between the tabs

        Repeater {
            model: root.tabs

            delegate: Rectangle {
                id: tabDelegate

                required property int index
                required property var modelData
                property bool selected: root.currentTab === index

                objectName: "selfTestTab_" + modelData.pane

                height: 31
                // 12 left | icon 15 | 7 gap | label | 13 right
                width: tabLabel.implicitWidth + 47
                topLeftRadius: 6
                topRightRadius: 6
                color: selected ? Theme.activeBg : "transparent"
                // Selection is state and still fades; hover is the app's shared
                // glow layer, so a tab lights exactly like a card or a row.
                Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                HoverGlow {
                    anchors.fill: parent
                    // The tab is squared at the bottom (it meets the bar's
                    // rule), so the hover wash has to be too.
                    radius: 0
                    topLeftRadius: parent.topLeftRadius
                    topRightRadius: parent.topRightRadius
                    hovered: tabHover.hovered && !parent.selected
                    glowColor: Theme.hoverBg
                }

                // 1.5px stroke, where a 24-grid glyph's 2 units come out as
                // 2 * 15/24 = 1.25px at this box, so they read heavier as well.
                // 1.25 here matches their weight, and 15 puts the row a step up.
                IconGlyph {
                    name: tabDelegate.modelData.icon
                    color: tabDelegate.selected ? Theme.accent : Theme.textSecondary
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    fit: true
                    strokeWidth: 1.25
                    width: 15; height: 15
                }
                Text {
                    id: tabLabel

                    x: 34
                    anchors.verticalCenter: parent.verticalCenter

                    // Heavier and lighter-on-dark than before: the tabs read as faint.
                    color: tabDelegate.selected ? Theme.textPrimary : Theme.iconChrome
                    font.family: Theme.fontFamily
                    font.pixelSize: 15
                    font.weight: tabDelegate.selected ? Font.Bold : Font.DemiBold
                    horizontalAlignment: Text.AlignLeft
                    text: tabDelegate.modelData.label
                    textFormat: Text.PlainText
                }
                Rectangle {
                    visible: tabDelegate.selected
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: -4
                    height: 2
                    radius: 1
                    color: Theme.accent
                }
                PositionHoverArea {
                    id: tabHover
                    anchors.fill: parent
                    onClicked: root.currentTab = tabDelegate.index
                }
                HoverDetail {
                    anchors.fill: parent
                    title: tabDelegate.modelData.label
                    detail: root.tabShortcut(tabDelegate.index)
                }
            }
        }
    }

    function tabShortcut(index) {
        const seqs = Hotkeys.sequences("libraryTabs")
        return index >= 0 && index < seqs.length ? seqs[index] : ""
    }
    Repeater {
        model: root.tabs
        delegate: Shortcut {
            required property int index
            sequence: root.tabShortcut(index)
            onActivated: root.currentTab = index
        }
    }
}