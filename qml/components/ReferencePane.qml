import QtQuick
import VGRPresenterUI
import "SearchWords.js" as SearchWords
import "../shortcuts"
import "HistoryWindow.js" as HistoryWindow

Item {
    id: root

    property int verseRowBuilds: 0
    property int verseRowDrops: 0
    property int hitRowBuilds: 0
    property int hitRowDrops: 0
    property int matchRowBuilds: 0
    property int matchRowDrops: 0
    property int peekRowBuilds: 0
    property int peekRowDrops: 0
    readonly property var probeEvals: ({ verse: 0, book: 0, chapter: 0, source: 0 })

    readonly property string paneTag: (root.adapter && root.adapter.contentType) ? root.adapter.contentType : "pane"

    // The tab bar's search box: a reference ("John 3:16") jumps there, anything else narrows the book list.
    property string filter: ""

    // THE ADAPTER (see the header for the contract). The wrappers set this;
    // everything data-shaped below reads it, never a service directly.
    property var adapter: null
    // Scripture-only chrome: the template panel and its options button.
    property bool supportsTemplates: true
    // The Table's sermon templates have no scripture-style placeholders to fall back to, so "Use default
    // template" (which just clears the pick back to the built-in one) doesn't apply there - Scripture keeps it.
    property bool showUseDefaultTemplateButton: true

    signal templateEditRequested(string templateId)
    signal goLiveRequested(string name, var slides)
    // A SHOW built on this pane from the paragraphs left ON in History ("Make show"): it is already a file
    // in the Shows library (category "Converted history") — the host opens it BY PATH on the Edit canvas, through
    // the usual unsaved-changes guard.
    signal dynamicShowBuilt(string path)
    // A suggestion row from the tab search box was accepted — carried up so the host can
    // route it back into the pane that offered it (see applySuggestion).
    signal suggestionChosen(var ref)

    // ---- what is open ----
    property string sourceId: ""
    property var books: []
    property int bookIndex: 0
    property int chapterNumber: 1
    property var chapterVerses: []       // [{ number, text }]
    property var chapterPassageIndex: null
    property int chapterToken: 0
    property bool chapterLoading: false
    property bool chapterSelectFirst: false
    property bool chapterSelectLast: false
    property double chapterStartedAt: 0
    property var pendingGoTo: null
    property var selected: []            // verse numbers, ascending
    property int anchorVerse: 0
    property string lineStepOwnerRef: ""
    property bool optionsOpen: false
    property bool searching: false
    property bool exact: false
    property bool scopeLock: false
    // The scope the lock currently names, resolved from what is open: "" / 0
    // mean "not locked", which is what every adapter without the feature reads.
    readonly property bool supportsChapterLock: !!(root.adapter && root.adapter.supportsChapterLock)
    readonly property string lockedBookId: (root.scopeLock && root.book) ? String(root.book.id) : ""
    readonly property int lockedChapter: root.scopeLock ? root.chapterNumber : 0
    readonly property string scopeName: {
        const b = root.book
        if (!b)
            return ""
        const titles = b.chapterTitles || []
        const idx = (b.chapters || []).indexOf(root.chapterNumber)
        if (idx >= 0 && titles[idx] !== undefined && String(titles[idx]) !== "")
            return String(titles[idx])
        return b.name + " " + root.chapterNumber
    }
    property var searchResults: []
    // ---- The columns: one set of widths per tab -------------------------------
    // Scripture and The Table are the same component, and one shared set of widths meant dragging a column in one tab
    // silently moved the other tab's columns. Each tab keeps its own keys (the store carries an older reader's shared
    // widths over to both tabs, once, when it loads).
    readonly property string widthKeyPrefix:
        "session." + ((root.adapter && root.adapter.optionsPrefix) ? String(root.adapter.optionsPrefix) : "reference")
        + "ReferencePane"
    property real booksColWidth: Number(SettingsService.values[root.widthKeyPrefix + "BooksWidth"] ?? 150)
    property real chaptersColWidth: Number(SettingsService.values[root.widthKeyPrefix + "ChaptersWidth"] ?? 52)
    property real previewColWidth: Number(SettingsService.values[root.widthKeyPrefix + "PreviewWidth"] ?? Math.max(320, Math.min(420, root.width * 0.3)))
    // Whether a width was already remembered before this pane ever auto-widened the chapters column for titles (below) - if so, that
    // remembered width IS the user's choice, and the auto-widen must not override it.
    readonly property bool chaptersWidthRemembered: SettingsService.values[root.widthKeyPrefix + "ChaptersWidth"] !== undefined
    Timer {
        id: saveColumnWidthsTimer
        interval: 500
        onTriggered: {
            SettingsService.setValue(root.widthKeyPrefix + "BooksWidth", Math.round(root.booksColWidth))
            SettingsService.setValue(root.widthKeyPrefix + "ChaptersWidth", Math.round(root.chaptersColWidth))
            SettingsService.setValue(root.widthKeyPrefix + "PreviewWidth", Math.round(root.previewColWidth))
        }
    }
    onBooksColWidthChanged: saveColumnWidthsTimer.restart()
    onChaptersColWidthChanged: saveColumnWidthsTimer.restart()
    onPreviewColWidthChanged: saveColumnWidthsTimer.restart()
    // An inactive row's text: dimmer than the bright, active-row text but still a tint of it, not the muddier grey `Theme.textSecondary`
    // reads as against these dark columns - the same "tint the real colour" idiom AppButton/NavItem already use elsewhere.
    readonly property color textDim: Qt.rgba(Theme.textPrimary.r, Theme.textPrimary.g, Theme.textPrimary.b, 0.62)
    // Bumped whenever the engine's side changes (a Bible finished installing, the template or an option changed), so the bindings that
    // ask the engine again notice.
    property int engineRevision: 0

    // ---- The tab's own rail (Sermons / History / Favourite / Frequently used) ----------------
    // A tab that BROWSES ITS SOURCES (Scripture's Bibles) supplies no `sidebarRows` and keeps
    // the source list. A tab with a FIXED set of sections (The Table) supplies them, and the
    // SHARED sidebar rows draw them. The list is re-asked whenever the engine's side or the
    // reader's record changes, which is what keeps the badges current.
    readonly property var sidebarRows: {
        root.engineRevision
        root.userRevision
        root.railRevision      // (a go-live moves the counts only when the passage is new to the record)
        root.sourceId          // (a section's counts are cited from the open source)
        return (root.adapter && root.adapter.sidebarRows) ? root.adapter.sidebarRows() : []
    }
    readonly property bool hasSidebarRows: root.sidebarRows.length > 0
    property string section: ""
    readonly property string activeSection: {
        const rows = root.sidebarRows
        if (rows.length === 0)
            return ""
        for (const row of rows)
            if (String(row.key) === root.section)
                return root.section
        return String(rows[0].key)
    }
    // The tab's BROWSE section keeps the pair of columns it always had — the years +
    // sermons pair in The Table, the books + chapters pair in Scripture. Every other
    // section stands one plain list in their room (see sectionRows).
    readonly property var browseSections: {
        if (root.adapter && root.adapter.browseSections)
            return root.adapter.browseSections
        return ["sermons"]
    }
    readonly property bool showingSermons: !root.hasSidebarRows
                                            || root.browseSections.indexOf(root.activeSection) >= 0
    readonly property real sectionColWidth: root.booksColWidth + root.chaptersColWidth
    // ONE list per section, from the adapter — [{ key, bookId, chapter, citation }]. Both
    // tabs read their own record service, so the list a section draws and the badge on its
    // row come from the same rows.
    readonly property var allSectionRows: {
        root.engineRevision
        root.userRevision
        root.sourceId          // (the rows are cited from the open source)
        if (!root.adapter || !root.hasSidebarRows || !root.adapter.sectionRows)
            return []
        // A use re-orders History and Frequently used only — Favourite and the browse pair stay put.
        if (root.activeSection === "history" || root.activeSection === "frequent")
            void root.useRevision
        // (a highlight shows its words, which are read in the background: ask again when they land)
        if (root.activeSection === "highlights")
            Deps.on(root.corpusRevision)
        return root.adapter.sectionRows(root.activeSection) || []
    }

    // ---- HISTORY BY DAY ----------------------------------------------------------------------------
    // Every History row carries when it was last used (`usedAt`, epoch ms). The History section's
    // header picks ONE day ("All dates" by default) and the list shows only that day's sermons — the
    // same day the header's Push button sends to a list variable. A day is its local midnight in ms.
    property string historyDay: "all"          // "all", or String(local midnight of the day)
    readonly property bool dayFiltering: root.activeSection === "history" && root.canPush
    // History is a list in its own right: it takes the room the paragraph column would have, and a
    // sermon is READ in Sermons (that is what the section is for) — a click on a History row opens the
    // sermon there, so the paragraphs never sit squeezed beside a two-line list.
    readonly property bool fullWidthSection: root.dayFiltering || root.listSection
    // ---- FAVOURITE AND FREQUENTLY USED: a list of their own, filtered by day ----------------------------------
    // Like History, they take the room of the browsing pair — just their content, with a day picker; a click opens
    // the sermon (or the starred paragraph) where sermons are read. Each keeps ITS OWN day (History's window, Push
    // and Auto are not touched by them). Favourite files a row by the day it was STARRED (a star made before that
    // was kept has none, and is listed under "All dates" only); Frequently used by the day it was last used.
    // Highlights is a list of the same kind, with no dates (and so no day picker).
    readonly property bool listSection: root.hasSidebarRows
        && (root.activeSection === "favourite" || root.activeSection === "frequent" || root.activeSection === "highlights"
            || root.searchSection)
    // Search History is a list of the same kind, with a From – To time within the picked day besides.
    readonly property bool searchSection: root.activeSection === "searches"
    property int searchFromMin: 0
    property int searchToMin: -1
    function inSearchTime(ms, day) {
        return HistoryWindow.inRange(ms, HistoryWindow.range(String(day), root.searchFromMin, root.searchToMin, Date.now()))
    }
    property var listDays: ({})            // section -> "all" or a day's local midnight (as a string)
    function listDateOf(row) {
        return Number(root.activeSection === "favourite" ? row.starredAt : row.usedAt) || 0
    }
    // The days the open list's rows fall on, newest first: [{ start, name, count }].
    readonly property var listDayOptions: {
        if (!root.listSection)
            return []
        const counts = {}
        for (const r of root.allSectionRows) {
            const at = root.listDateOf(r)
            if (at > 0) {
                const start = root.dayStartOf(at)
                counts[start] = (counts[start] ?? 0) + 1
            }
        }
        return Object.keys(counts).map(Number).sort((a, b) => b - a)
            .map((start) => ({ start: start, name: root.dayName(start), count: counts[start] }))
    }
    // The chosen day, or "all" when it holds nothing any more.
    readonly property string listDay: {
        const day = String(root.listDays[root.activeSection] ?? "all")
        return day !== "all" && root.listDayOptions.some((d) => String(d.start) === day) ? day : "all"
    }
    function setListDay(day) {
        const next = Object.assign({}, root.listDays)
        next[root.activeSection] = String(day)
        root.listDays = next
    }
    readonly property var listRows: root.listDay === "all" ? root.allSectionRows
        : root.allSectionRows.filter((r) => root.listDateOf(r) > 0
                                     && String(root.dayStartOf(root.listDateOf(r))) === root.listDay
                                     && (!root.searchSection || root.inSearchTime(root.listDateOf(r), root.listDay)))
    // A row of Favourite / Frequently used: opened where sermons are read (a starred paragraph, at that paragraph).
    // Back to where sermons are READ (the tab's first browsing section) — a History / Favourite / Frequently used
    // row opens there.
    function showBrowseSection() {
        const browse = root.browseSections.length > 0 ? String(root.browseSections[0]) : ""
        if (browse !== "")
            root.section = browse
    }
    function openListRow(row) {
        if (!row)
            return
        root.showBrowseSection()
        if (row.search === true)
            root.openWordSearch(String(row.words))
        else if (row.highlight === true)
            root.goTo({ bookId: row.bookId, chapter: Number(row.chapter), verseStart: Number(row.number),
                        verseEnd: Number(row.verseEnd) })
        else if (row.number !== undefined)
            root.openFavouritePart(row)
        else
            root.openSermonRow(row)
    }
    // ---- WHAT A PUSH SENDS: which sermons, and which paragraphs of each ------------------------------
    // Every sermon of the list is switched ON until the reader switches it off; a sermon's paragraphs
    // start as the ones read (what the tab recorded) and the reader ticks the rest by hand. These
    // choices are for the NEXT push only — nothing here is saved or written to the record.
    property var historyOff: ({})        // sermon key -> true when switched off
    property var partPicks: ({})         // sermon key -> { "<number>": true } — the reader's own paragraph picks
    property string historyExpandedKey: ""
    property int pickRevision: 0
    function sermonPicked(key) {
        void root.pickRevision
        return root.historyOff[String(key)] !== true
    }
    function setSermonPicked(key, on) {
        const next = Object.assign({}, root.historyOff)
        if (on)
            delete next[String(key)]
        else
            next[String(key)] = true
        root.historyOff = next
        root.pickRevision++
    }
    function pickedSermonCount() {
        void root.pickRevision
        let n = 0
        for (const r of root.sectionRows)
            if (root.historyOff[String(r.key)] !== true)
                ++n
        return n
    }
    function setAllSermonsPicked(on) {
        const next = {}
        if (!on)
            for (const r of root.sectionRows)
                next[String(r.key)] = true
        root.historyOff = next
        root.pickRevision++
    }
    // The paragraphs the tab recorded as read (and still includes) for a sermon: [numbers].
    function readNumbersOf(row) {
        // (re-read when paragraphs / verses are recorded as read — without this, History's "Verses: …" line kept
        // what it showed until the list was rebuilt by leaving and coming back)
        void root.readRevision
        void root.userRevision
        const ad = root.adapter
        if (!(ad && ad.readIncludedNumbers))
            return []
        return (ad.readIncludedNumbers(String(row.bookId), Number(row.chapter)) || []).map((n) => Number(n))
    }
    // The paragraphs that would be pushed for a sermon: the reader's own picks, else the ones read.
    function pickedNumbersOf(row) {
        void root.pickRevision
        void root.readRevision
        const own = root.partPicks[String(row.key)]
        const numbers = own !== undefined ? Object.keys(own).map((k) => Number(k)) : root.readNumbersOf(row)
        return numbers.sort((a, b) => a - b)
    }
    // [1, 2, 3, 4, 5, 9] -> "1-5, 9"  (the words the rail and a slide use)
    function partsLabel(numbers) { return HistoryWindow.partsLabel(numbers) }
    function partsTextOf(row) {
        return root.partsLabel(root.pickedNumbersOf(row))
    }
    // The paragraphs the record has been through and this row leaves OUT of a show: read \u2212 on air.
    function excludedCountOf(row) {
        void root.pickRevision
        void root.userRevision
        void root.readRevision
        const ad = root.adapter
        if (!(ad && ad.readParts))
            return 0
        // The record already counts what each run leaves out (`excludedCount`, see ReadLog::rows), so this adds
        // up its answer instead of walking every run's range again — and it no longer silently treats the
        // reader's own private picks as "read".
        let off = 0
        for (const run of ad.readParts(String(row.bookId), Number(row.chapter)) || [])
            off += Number(run.excludedCount ?? 0)
        return Math.max(0, off)
    }
    // Drop one of the reader's own picks for a sermon (its paragraphs then follow the record again).
    function forgetPartPick(key, number) {
        const own = root.partPicks[String(key)]
        if (own === undefined || own[String(number)] === undefined)
            return
        const set = Object.assign({}, own)
        delete set[String(number)]
        const next = Object.assign({}, root.partPicks)
        if (Object.keys(set).length === 0)
            delete next[String(key)]
        else
            next[String(key)] = set
        root.partPicks = next
    }
    function togglePart(row, number) {
        const key = String(row.key)
        const ad = root.adapter
        const n = Number(number)
        // A PARAGRAPH THE RECORD HAS BEEN THROUGH is switched on the record, not on a private pick: the
        // History section's switch and the record's own readOff list are one and the same answer, so a
        // paragraph turned off here is off for the push and for a show built from the reads too.
        if (ad && ad.isPartRead && ad.setPartReadIncluded
                && ad.isPartRead(String(row.bookId), Number(row.chapter), n)) {
            const on = ad.isPartReadIncluded
                       ? ad.isPartReadIncluded(String(row.bookId), Number(row.chapter), n)
                       : root.readNumbersOf(row).indexOf(n) >= 0
            root.forgetPartPick(key, n)
            ad.setPartReadIncluded(String(row.bookId), Number(row.chapter), n, !on)
            root.pickRevision++
            return
        }
        const current = root.pickedNumbersOf(row)
        const set = {}
        for (const n of current)
            set[String(n)] = true
        if (set[String(number)])
            delete set[String(number)]
        else
            set[String(number)] = true
        const next = Object.assign({}, root.partPicks)
        next[key] = set
        root.partPicks = next
        // Choosing a paragraph is choosing its sermon.
        const off = Object.assign({}, root.historyOff)
        delete off[key]
        root.historyOff = off
        root.pickRevision++
    }
    // The paragraphs READ in a sermon, for the open row: [{ number, text, picked, read, excluded }];
    // `picked` is what would be pushed, `excluded` the read ones left off a show.
    function paragraphsOf(row) {
        void root.pickRevision
        void root.readRevision
        const ad = root.adapter
        if (!(ad && ad.chapter))
            return []
        const verses = ad.chapter(root.sourceId, String(row.bookId), Number(row.chapter)) || []
        // ON AIR: the paragraphs that would go into a show / a push right now …
        const held = {}
        for (const n of root.pickedNumbersOf(row))
            held[String(n)] = true
        // … and READ AT ALL: every paragraph of every run the record has for this sermon, switched
        // off ones included — that difference is what the row shows as "off".
        const ever = {}
        if (ad.readParts) {
            for (const run of ad.readParts(String(row.bookId), Number(row.chapter)) || []) {
                const first = Number(run.first)
                const last = Number(run.last)
                for (let i = first; i <= last; ++i)
                    ever[String(i)] = true
            }
        }
        const out = []
        const seen = {}
        for (const v of verses) {
            const n = Number(v.number)
            // ONLY THE PARAGRAPHS THAT WERE READ are listed — the rest of the sermon is not History.
            if (!(n > 0) || seen[String(n)] || ever[String(n)] !== true)
                continue
            seen[String(n)] = true
            const inShow = held[String(n)] === true
            // (every row here is `ever` by the test above: `read` is what got it past the filter)
            out.push({ number: n, text: String(v.text ?? ""), picked: inShow, read: true,
                       excluded: !inShow })
        }
        return out
    }
    // ---- WHERE A PUSH GOES: the list variable chosen in the header -------------------------------------
    // The reader names ONE target ("To: Today's History") and the Push button sends the picked sermons and
    // paragraphs there. With nothing chosen the first list variable is the target; with none at all the
    // button asks for one to be made.
    property string pushTargetId: ""
    readonly property var pushTarget: {
        void ListVariableService.revision
        if (root.pushTargetId === "")
            return null
        for (const v of FunctionsVariables.items)
            if (String(v.id) === root.pushTargetId)
                return v
        return null
    }
    // The variables a push can go to: ALL of them, always — a variable is meant to be reused service after
    // service (the dynamic show bound to it never needs editing). A list takes more entries from either tab
    // (The Table and Scripture interleave by time); a text variable becomes a list when pushed into, and one
    // holding typed words is asked about first (pushHistory).
    function pushTargets() {
        void ListVariableService.revision
        const out = []
        for (const v of FunctionsVariables.items)
            if (String(v.name ?? "").trim() !== "")
                out.push(v)
        return out
    }
    function pushToTarget() {
        const target = root.pushTarget
        if (!target) {
            EventBus.notify(qsTr("Choose a variable to push to. Variables are made in the Functions tab."),
                            "info", qsTr("Speaker Ref"))
            return
        }
        root.pushHistory("day:" + String(target.id), null)
    }

    // ---- AUTO PUSH: the variable follows History by itself ---------------------------------------------
    // Two services in a day: at the start of the second press "Service started now" (or set the window to
    // "10:00 – Now") and switch Auto on. Every change in the window — a new sermon or chapter used, more
    // paragraphs or verses gone on air — is pushed by itself. A row switched OFF in History turns its entry
    // off; an entry switched off by hand stays off (a push never turns one back on). Auto works from
    // whichever section or tab is open, and stops when switched off.
    //
    // THE VARIABLE MATCHES THE WINDOW — there is no Add / Replace to choose. Every push (Auto or the Push
    // button) adds what is in the window and takes out THIS tab's entries that fall outside it (the window
    // moved, a new service began). The other tab's entries in the same variable are never touched.
    property bool autoPush: false
    // TODAY FOLLOWS THE CALENDAR. When the reader picked "Today", the window is the current service: it
    // moves on by itself when "From" comes round again (and so does the variable, through the rule above).
    property bool followToday: false
    // When the current service began (see serviceStart), kept with the saved setting.
    property real lastServiceStart: 0
    Timer {
        interval: 60000
        repeat: true
        running: root.followToday
        onTriggered: {
            // The window only moves when a NEW SERVICE begins (From came round again): only then is there
            // anything for Auto to do. Every other minute is a no-op.
            const start = root.serviceStart(Date.now())
            if (start === root.lastServiceStart)
                return
            root.lastServiceStart = start
            if (root.autoPush)
                autoSyncTimer.restart()
        }
    }
    // Take this tab's entries that fall outside the window out of `listId` (one call, one write:
    // listvar::pruneSource touches only this tab's entries). `keep` may be handed in when the caller
    // already resolved the window's entries.
    function pruneToWindow(listId, keep) {
        if (keep === undefined) {
            keep = []
            for (const r of root.windowRows()) {
                const entry = root.adapter.historyEntry(String(r.bookId), Number(r.chapter))
                if (entry && entry.key !== undefined)
                    keep.push(String(entry.source) + ":" + String(entry.key))
            }
        }
        ListVariableService.pruneSource(listId, String(root.adapter.contentType ?? ""), keep)
    }
    // UPSERT ONLY. Auto remembers, per History row, what it last sent (`autoSent`: row key -> { sig, eid },
    // for the variable `autoSentList`). A row is sent again only when it is NEW to the window or CHANGED —
    // its switch, its time used, or its on-air paragraphs. Rows already sent as they are cost nothing: no
    // engine look-up, no push. Entries are taken out only when a row LEFT the window (or on the first run,
    // which may be in a later service than the variable was filled in).
    property var autoSent: ({})
    property string autoSentList: ""
    function autoRowSig(r) {
        const picked = root.sermonPicked(r.key)
        return (picked ? "1" : "0") + "|" + String(r.usedAt ?? "") + "|" + (picked ? root.partsTextOf(r) : "")
    }
    // What is in the variable right now, as Auto's memory (after a full push: nothing to re-send).
    function rememberSent(listId) {
        const sent = {}
        for (const r of root.windowRows()) {
            const entry = root.adapter.historyEntry(String(r.bookId), Number(r.chapter))
            if (entry && entry.key !== undefined)
                sent[r.key] = { sig: root.autoRowSig(r), eid: String(entry.source) + ":" + String(entry.key) }
        }
        root.autoSent = sent
        root.autoSentList = listId
    }
    function setAutoPush(on) {
        if (!on) {
            root.autoPush = false
            return
        }
        if (!root.pushTarget) {
            EventBus.notify(qsTr("Choose the variable Auto should keep filling (To: ▾)."), "info", qsTr("Speaker Ref"))
            return
        }
        // The first push, like the Push button. NO QUESTION — Auto is set up once and then runs
        // under service pressure; a text variable holding words simply becomes the list (told, not asked).
        root.pushHistory("day:" + String(root.pushTarget.id), null, true)
        root.rememberSent(String(root.pushTarget.id))   // the next change is measured from here
        root.autoPush = true
    }
    function autoSync() {
        if (!root.autoPush || !root.canPush)
            return
        const target = root.pushTarget
        if (!target)
            return
        const listId = String(target.id)
        // A different variable (or the first run since launch): nothing has been sent to it yet.
        const firstRun = root.autoSentList !== listId
        if (firstRun) {
            root.autoSent = ({})
            root.autoSentList = listId
        }
        // Auto never stops to ask: a text variable it is pointed at becomes a list (its words replaced).
        if (!FunctionsVariables.isList(target)) {
            const words = String(target.text ?? "").trim()
            FunctionsVariables.makeList(listId, true)
            if (words !== "")
                EventBus.notify(qsTr("“%1” is now a list filled from Speaker Ref (it held “%2”).")
                                .arg(String(target.name)).arg(words), "info", qsTr("Speaker Ref"))
        }
        const before = root.autoSent
        const now = {}
        const entries = []
        for (const r of root.windowRows()) {
            const sig = root.autoRowSig(r)
            const sent = before[r.key]
            if (sent && sent.sig === sig) {
                now[r.key] = sent          // already in the variable as it is: not sent again
                continue
            }
            const entry = root.adapter.historyEntry(String(r.bookId), Number(r.chapter))
            if (!entry || entry.key === undefined)
                continue
            const eid = String(entry.source) + ":" + String(entry.key)
            now[r.key] = { sig: sig, eid: eid }
            if (root.sermonPicked(r.key)) {
                entry.parts = root.partsTextOf(r)
                entries.push(entry)        // new, or its paragraphs / time changed
            } else {
                ListVariableService.setEntryOn(listId, eid, false)   // switched off in History
            }
        }
        if (entries.length > 0)
            ListVariableService.push(listId, entries)   // the upsert: adds / refreshes, keeps every switch
        // The variable matches the window: a row that LEFT it (the window moved, a new service began) takes
        // this tab's entry out — Sunday's service does not sit under Wednesday's. The first run checks too.
        let left = firstRun
        for (const key in before)
            if (!(key in now)) {
                left = true
                break
            }
        if (left) {
            const keep = []
            for (const key in now)
                keep.push(now[key].eid)
            root.pruneToWindow(listId, keep)
        }
        root.autoSent = now
    }
    // Settle first: one read can move the record several times in a row.
    Timer {
        id: autoSyncTimer
        interval: 600
        onTriggered: root.autoSync()
    }
    onHistoryAllRowsChanged: if (root.autoPush) autoSyncTimer.restart()
    onPickRevisionChanged: if (root.autoPush) autoSyncTimer.restart()
    onHistoryFromMinChanged: { if (root.autoPush) autoSyncTimer.restart(); root.saveHistoryAuto() }
    onHistoryToMinChanged: { if (root.autoPush) autoSyncTimer.restart(); root.saveHistoryAuto() }
    onHistoryDayChanged: { if (root.autoPush) autoSyncTimer.restart(); root.saveHistoryAuto() }
    onAutoPushChanged: { if (root.autoPush) autoSyncTimer.restart(); root.saveHistoryAuto() }
    onPushTargetIdChanged: { root.saveHistoryAuto(); root.shareTarget() }
    // ONE VARIABLE FOR BOTH TABS. The variable chosen in one tab is remembered in the other's saved setting
    // too (by its id, so renaming the variable changes nothing), and a tab takes a choice written to its own
    // setting from outside (adoptOwnWindow). Auto stays per tab.
    function shareTarget() {
        if (!root.historyAutoRestored || !SettingsService.ready || root.pushTargetId === "")
            return
        const otherKey = root.windowLeads ? "session.scriptureHistoryAuto" : "session.tableHistoryAuto"
        let s = {}
        try {
            const raw = String(SettingsService.values[otherKey] ?? "")
            s = raw !== "" ? JSON.parse(raw) : {}
        } catch (e) {
            console.warn("ReferencePane: the other tab's History setting could not be read — " + e)
            s = {}
        }
        if (String(s.target ?? "") === root.pushTargetId)
            return
        s.target = root.pushTargetId
        SettingsService.setValue(otherKey, JSON.stringify(s))
    }

    // ---- AUTO STAYS ON ACROSS A RESTART ----------------------------------------------------------------
    // Auto, its variable, the day and the time window are kept per tab under "session.<tab>HistoryAuto"
    // (declared in AppSettings). TODAY is kept as "today", so the next morning the window is that day's,
    // not a stale date. Coming back on, Auto just resumes following History.
    readonly property string historyAutoKey: (root.adapter && root.adapter.contentType)
        ? "session." + String(root.adapter.contentType) + "HistoryAuto" : ""
    property bool historyAutoRestored: false
    function saveHistoryAuto() {
        if (root.historyAutoKey === "" || !root.historyAutoRestored || !SettingsService.ready)
            return
        const text = JSON.stringify({
            auto: root.autoPush,
            target: root.pushTargetId,
            day: root.followToday ? "today" : root.historyDay,
            // the service this was last written in
            lastStart: root.followToday ? root.serviceStart(Date.now()) : 0,
            from: root.historyFromMin,
            to: root.historyToMin,
            override: root.windowOverride   // (a following tab: its own time instead of The Table's)
        })
        if (String(SettingsService.values[root.historyAutoKey] ?? "") !== text)
            SettingsService.setValue(root.historyAutoKey, text)
    }
    function restoreHistoryAuto() {
        if (root.historyAutoRestored || root.historyAutoKey === "" || !SettingsService.ready)
            return
        const raw = String(SettingsService.values[root.historyAutoKey] ?? "")
        if (raw !== "") {
            try {
                const s = JSON.parse(raw)
                root.pushTargetId = String(s.target ?? "")
                // Nothing chosen in this tab yet: take the variable chosen in the other one.
                if (root.pushTargetId === "") {
                    try {
                        const other = JSON.parse(String(SettingsService.values[root.windowLeads ? "session.scriptureHistoryAuto"
                                                                                                 : "session.tableHistoryAuto"] ?? "") || "{}")
                        root.pushTargetId = String(other.target ?? "")
                    } catch (e2) {
                        console.warn("ReferencePane: the other tab's History setting could not be read — " + e2)
                    }
                }
                const today = String(root.dayStartOf(Date.now()))
                root.followToday = s.day === "today"
                root.historyDay = root.followToday ? today : String(s.day ?? "all")
                root.historyFromMin = Number(s.from ?? 0)
                root.historyToMin = Number(s.to ?? -1)
                root.windowOverride = s.override === true
                // Set up for Sunday's 10:00 service, opened on Wednesday after 10:00: the window is now
                // Wednesday's service, so the next push takes Sunday's entries out (the variable matches the
                // window). Opened at 01:00 after a 22:00 service: still the same one.
                if (root.followToday)
                    root.lastServiceStart = root.serviceStart(Date.now())
                root.autoPush = s.auto === true && root.pushTargetId !== ""
            } catch (e) {
                console.warn("ReferencePane: History auto push could not be read back — " + e)
            }
        }
        root.historyAutoRestored = true   // from here on every change is written
        root.applyLeadWindow()            // a following tab takes The Table's window (unless overridden)
    }
    // (SettingsService announces `ready` through `changed`; the restore runs once, then returns at once.)
    Connections {
        target: SettingsService
        enabled: !root.historyAutoRestored
        function onChanged() { root.restoreHistoryAuto() }
    }
    onHistoryAutoKeyChanged: root.restoreHistoryAuto()

    // ---- ONE TIME WINDOW FOR BOTH TABS -------------------------------------------------------------------
    // The Table's day and time window LEAD: Scripture follows them (read from The Table's saved
    // "session.tableHistoryAuto", live), so one service window covers both. Setting Scripture's own day or
    // time in its tab is an OVERRIDE — kept until the top bar's "Service started now" sets both again.
    readonly property bool windowLeads: !!root.adapter && String(root.adapter.contentType ?? "") === "table"
    readonly property string leadWindowKey: "session.tableHistoryAuto"
    property bool windowOverride: false
    function applyLeadWindow() {
        if (root.windowLeads || root.windowOverride || !SettingsService.ready)
            return
        const raw = String(SettingsService.values[root.leadWindowKey] ?? "")
        if (raw === "")
            return
        try {
            const s = JSON.parse(raw)
            root.followToday = s.day === "today"
            root.historyDay = root.followToday ? String(root.dayStartOf(Date.now())) : String(s.day ?? "all")
            root.historyFromMin = Number(s.from ?? 0)
            root.historyToMin = Number(s.to ?? -1)
        } catch (e) {
            console.warn("ReferencePane: The Table's History time could not be read — " + e)
        }
    }
    // Every change the READER makes to the window comes through here (the day menu, the time pickers, the
    // quick buttons): in a following tab it becomes an override.
    function userSetWindow(changes) {
        if (changes.followToday !== undefined)
            root.followToday = changes.followToday
        if (changes.day !== undefined)
            root.historyDay = String(changes.day)
        if (changes.from !== undefined)
            root.historyFromMin = Number(changes.from)
        if (changes.to !== undefined)
            root.historyToMin = Number(changes.to)
        if (!root.windowLeads)
            root.windowOverride = true
        root.saveHistoryAuto()
    }
    // (The quick button — "Service started now" — is in the app's top bar, AppHeader: it writes BOTH tabs'
    // window and clears Scripture's override, so after a press both tabs count from the same minute.)
    Connections {
        target: SettingsService
        enabled: !root.windowLeads
        function onValueChanged(key) {
            if (key === root.leadWindowKey)
                root.applyLeadWindow()
        }
    }
    // A tab takes a window written to its OWN setting from outside it (the top bar's button writes both
    // tabs' settings directly, with Scripture's override cleared). Its own writes come back here too, and
    // change nothing.
    function adoptOwnWindow() {
        if (!root.historyAutoRestored || !SettingsService.ready)
            return
        const raw = String(SettingsService.values[root.historyAutoKey] ?? "")
        if (raw === "")
            return
        try {
            const s = JSON.parse(raw)
            if (!root.windowLeads && root.windowOverride !== (s.override === true))
                root.windowOverride = s.override === true
            if (String(s.target ?? "") !== "" && root.pushTargetId !== String(s.target))
                root.pushTargetId = String(s.target)   // chosen in the other tab
            const followToday = s.day === "today"
            const day = followToday ? String(root.dayStartOf(Date.now())) : String(s.day ?? "all")
            if (root.followToday !== followToday)
                root.followToday = followToday
            if (root.historyDay !== day)
                root.historyDay = day
            if (root.historyFromMin !== Number(s.from ?? 0))
                root.historyFromMin = Number(s.from ?? 0)
            if (root.historyToMin !== Number(s.to ?? -1))
                root.historyToMin = Number(s.to ?? -1)
        } catch (e) {
            console.warn("ReferencePane: this tab's History time could not be read — " + e)
        }
    }
    Connections {
        target: SettingsService
        enabled: root.historyAutoRestored
        function onValueChanged(key) {
            if (key === root.historyAutoKey)
                root.adoptOwnWindow()
        }
    }

    function openHistoryRow(row) {
        if (!row)
            return
        root.showBrowseSection()
        root.openSermonRow(row)
    }
    // A paragraph's line in History: the sermon opens where sermons are read, AT that paragraph (picked).
    function openHistoryPart(row, number) {
        if (!row)
            return
        root.showBrowseSection()
        root.column = 2
        root.goTo({ bookId: String(row.bookId), chapter: Number(row.chapter),
                    verseStart: Number(number), verseEnd: Number(number) })
        root.noteSermonUsed(row.bookId, row.chapter)
        Qt.callLater(root.revealSectionSermon)
    }
    // (The window arithmetic lives in HistoryWindow.js, tested on its own by tools/tests/history_window_test.mjs.)
    function dayStartOf(ms) { return HistoryWindow.dayStartOf(ms) }
    function dayEndOf(startMs) { return HistoryWindow.dayEndOf(startMs) }
    function dayName(startMs) {
        const today = root.dayStartOf(Date.now())
        if (Number(startMs) === today)
            return qsTr("Today")
        if (Number(startMs) === root.dayStartOf(today - 12 * 3600 * 1000))
            return qsTr("Yesterday")
        const d = new Date(Number(startMs))
        // (the year only when it is not this one, so the day picker's entries are not cut short)
        return Qt.formatDate(d, d.getFullYear() === new Date().getFullYear() ? "ddd d MMM" : "ddd d MMM yyyy")
    }
    // How many History rows a day holds INSIDE the time window — the number the list will show when that
    // day is picked (Today = the current service). A day's raw total would promise rows the window hides.
    function windowCountOf(dayStart) {
        const isToday = Number(dayStart) === root.dayStartOf(Date.now())
        const range = HistoryWindow.range(isToday ? "today" : String(dayStart),
                                          root.historyFromMin, root.historyToMin, Date.now())
        let n = 0
        for (const r of root.historyAllRows)
            if (HistoryWindow.inRange(Number(r.usedAt), range))
                ++n
        return n
    }
    // THE HISTORY ROWS, whatever section is open — the auto push follows History while the reader is in
    // Sermons (or another tab), so the day, the time window and the push must not depend on the list shown.
    // Only built while something looks at it — the History section open, or Auto following it. In
    // Sermons with Auto off, a go-live does not rebuild History, its day picker and its counts.
    readonly property bool historyWanted: root.activeSection === "history" || root.autoPush
    readonly property var historyAllRows: {
        root.engineRevision
        root.userRevision
        root.useRevision
        root.sourceId
        if (!root.historyWanted || !root.canPush || !root.adapter.sectionRows)
            return []
        return root.adapter.sectionRows("history") || []
    }
    // The History rows inside the chosen day and time window (all of them for "All dates").
    function windowRows() {
        if (root.effectiveDay === "all")
            return root.historyAllRows
        const range = root.dayRange()
        return root.historyAllRows.filter((r) => Number(r.usedAt) >= range.from && Number(r.usedAt) < range.to)
    }
    // The days that have History, newest first: [{ start, name, count }].
    readonly property var historyDays: {
        const out = []
        for (const row of root.historyAllRows) {
            if (row.usedAt === undefined)
                continue
            const start = root.dayStartOf(row.usedAt)
            const last = out.length > 0 ? out[out.length - 1] : null
            if (last && last.start === start)
                ++last.count
            else
                out.push({ start: start, name: root.dayName(start), count: 1 })
        }
        return out
    }
    // The chosen day, or "all" when it has no History any more.
    readonly property string effectiveDay: {
        if (root.followToday)
            return "today"   // the current SERVICE (see serviceStart), not a calendar date
        if (root.historyDay === "all")
            return "all"
        for (const d of root.historyDays)
            if (String(d.start) === root.historyDay)
                return root.historyDay
        return "all"
    }
    readonly property string effectiveDayName: {
        if (root.effectiveDay === "all")
            return qsTr("All dates")
        if (root.effectiveDay === "today")
            return qsTr("Today")
        return root.dayName(Number(root.effectiveDay))
    }
    // [from, to) of the chosen day in epoch ms; to = 0 means no end ("all dates").
    // THE TIME FRAME within the chosen day: "00:00 – now", or "00:00 – 11:30", or "09:00 – 12:00". In
    // minutes after midnight; `historyToMin` -1 = "now" (the end of the day — nothing is used later than
    // now anyway). The list, its counts and Push all use the same window.
    property int historyFromMin: 0
    property int historyToMin: -1
    function clockText(minutes) { return HistoryWindow.clockText(minutes) }
    // Every half hour of the day, as SelectField options.
    function timeOptions(withNow) {
        const out = []
        if (withNow)
            out.push({ label: qsTr("Now"), value: "-1" })
        for (let m = withNow ? 30 : 0; m < 24 * 60; m += 30)
            out.push({ label: root.clockText(m), value: String(m) })
        return out
    }
    // TODAY = THE CURRENT SERVICE: it began at the most recent "From" time, which can be yesterday — a
    // 22:00 service is still the same service at 01:00. The next one begins when "From" comes round again.
    function serviceStart(nowMs) { return HistoryWindow.serviceStart(nowMs, root.historyFromMin) }
    function dayRange() {
        return HistoryWindow.range(root.effectiveDay, root.historyFromMin, root.historyToMin, Date.now())
    }
    readonly property var sectionRows: root.dayFiltering ? root.windowRows()
                                     : root.listSection ? root.listRows : root.allSectionRows
    // A row's "when": the time for today's rows, the day for older ones.
    function usedAtText(ms) {
        const t = Number(ms)
        if (!(t > 0))
            return ""
        return root.dayStartOf(t) === root.dayStartOf(Date.now())
               ? Qt.formatTime(new Date(t), "h:mm ap") : Qt.formatDate(new Date(t), "d MMM")
    }
    function sectionEmptyText() {
        // History that HAS entries, none of them in the chosen day and time: say so (for every
        // tab — "nothing opened yet" there reads as lost history).
        if (root.activeSection === "history" && root.allSectionRows.length > 0)
            return root.historyFromMin > 0 || root.historyToMin >= 0
                   ? qsTr("Nothing was used on this day between %1 and %2.")
                         .arg(root.clockText(root.historyFromMin))
                         .arg(root.historyToMin < 0 ? qsTr("now") : root.clockText(root.historyToMin))
                   : qsTr("Nothing was used on this day.")
        if (root.adapter && root.adapter.sectionEmptyText)
            return root.adapter.sectionEmptyText(root.activeSection)
        if (root.searchSection)
            return root.allSectionRows.length > 0 ? qsTr("No searches at that day and time.")
                                                   : qsTr("No searches yet — what you search for in this tab lands here.")
        if (root.activeSection === "history")
            return qsTr("No sermons opened yet — a sermon you open or put on air lands here.")
        if (root.activeSection === "favourite")
            return qsTr("Nothing starred yet — star a paragraph with the ☆ beside its pencil, or a sermon with the ☆ beside its name.")
        if (root.activeSection === "frequent")
            return qsTr("Nothing used yet — the sermons you use most gather here.")
        if (root.activeSection === "highlights")
            return qsTr("No highlights yet — drag across some words on the preview, then press Highlight.")
        return ""
    }
    // ---- PUSHING HISTORY into a list variable (Functions · Variables) -----------------------------
    // A tab whose adapter can hand over a History row as a list entry (historyEntry) lets its History
    // be pushed into a LIST variable: the sermons switched on, each with the paragraphs picked. The entries (citation + the paragraphs read) are the tab's; where they go, and
    // how a slide draws them, is the variable's (ListVariableService). Nothing here edits the record.
    readonly property bool canPush: !!(root.adapter && root.adapter.historyEntry)
    // A tab whose adapter knows its READ PARAGRAPHS (readParts / isPartReadIncluded /
    // setPartReadIncluded) can turn one on or off from a History row itself: the run stays in
    // the record — the reader did read it — only the paragraphs left ON go into a show.
    readonly property bool canReadToggle: !!(root.adapter && root.adapter.readParts
                                             && root.adapter.setPartReadIncluded
                                             && root.adapter.isPartReadIncluded)
    // Which History rows have their paragraph chips open (see the section delegate): a toggle
    // re-publishes the record, the list's model is re-cut, and the row must re-open where it was.
    property var readOpenRows: ({})
    function toggleReadOpen(key) {
        const want = String(key)
        const next = Object.assign({}, root.readOpenRows)
        if (next[want] === true)
            delete next[want]
        else
            next[want] = true
        root.readOpenRows = next
    }
    property var pushRow: null   // the History row the menu was opened on
    // scope "one" = the clicked row; "day" = every sermon of the day chosen in the header.
    // The right-click menu of one History row: push JUST that sermon (with its picked paragraphs).
    function pushMenuModel(scope) {
        const out = []
        for (const v of root.pushTargets())
            out.push({ id: scope + ":" + v.id, label: qsTr("Push to \u201C%1\u201D").arg(String(v.name)) })
        return out
    }
    // REUSABLE VARIABLES: the same variable (and the dynamic show bound to it) is refilled every service
    // instead of a new one being made — the header's Push makes it match the window (see pruneToWindow).
    // A text variable that already HAS words is asked about first.
    property var pendingPush: null     // { action, row } waiting on the replace-the-words question
    function pushHistory(action, row, wordsConfirmed) {
        if (!root.canPush)
            return
        const at = String(action).indexOf(":")
        const scope = String(action).slice(0, at)
        let listId = String(action).slice(at + 1)
        // The sermons switched on (or the one clicked), each with exactly the paragraphs picked for it.
        const rows = scope === "day" ? root.windowRows().filter((r) => root.sermonPicked(r.key)) : [row]
        const entries = []
        for (const r of rows) {
            const entry = root.adapter.historyEntry(String(r.bookId), Number(r.chapter))
            if (!entry || entry.key === undefined)
                continue
            entry.parts = root.partsTextOf(r)
            entries.push(entry)
        }
        if (entries.length === 0) {
            EventBus.notify(scope === "day" ? qsTr("No sermon is switched on to push.")
                                            : qsTr("That sermon could not be found to push."), "info", qsTr("Speaker Ref"))
            return
        }
        if (listId === "") {
            EventBus.notify(qsTr("Choose a variable to push to. Variables are made in the Functions tab."),
                            "info", qsTr("Speaker Ref"))
            return
        }
        // A text variable becomes a list variable the moment something is pushed into it. One that holds
        // typed words is asked about first (the words would be replaced), then pushed on the answer.
        for (const v of FunctionsVariables.items) {
            if (String(v.id) !== listId || FunctionsVariables.isList(v))
                continue
            if (!FunctionsVariables.isEmpty(v) && wordsConfirmed !== true) {
                root.pendingPush = { action: scope + ":" + listId, row: row }
                replaceWordsConfirm.variableName = String(v.name)
                replaceWordsConfirm.words = String(v.text ?? "")
                replaceWordsConfirm.open()
                return
            }
            FunctionsVariables.makeList(listId, true)
        }
        root.pushTargetId = listId   // the next push goes where this one did
        const moved = ListVariableService.push(listId, entries)
        // The header's Push makes the variable match the window (this tab's entries outside it go); a
        // single row pushed from its menu only adds that row.
        if (scope === "day")
            root.pruneToWindow(listId)
        let name = listId
        for (const v of FunctionsVariables.items)
            if (v.id === listId)
                name = String(v.name)
        EventBus.notify(moved > 0
                        ? qsTr("Pushed %n entries to \u201C%1\u201D.", "", moved).arg(name)
                        : qsTr("\u201C%1\u201D already has that.").arg(name), "info", qsTr("Speaker Ref"))
    }

    // ---- A SLIDE SHOW FROM THE PARAGRAPHS LEFT ON ----------------------------------------------------
    // "Make show": every sermon switched on in History contributes the paragraphs still ON for it (not the
    // ones turned off), and the slides those make become ONE show in the Shows library, in its own
    // category "Converted history" — a show like any other there, styled by the show template. Written to its own
    // file, so whatever is open on the Edit canvas is untouched until the host opens this one by path.
    property var showBuildJobs: ({})   // job token -> { path, name, summary, reopen }
    readonly property bool canBuildShow: !!(root.adapter && root.adapter.slides) && root.dayFiltering
    // ONE SHOW PER SERVICE, UPSERTED. Make show writes "Reads \u00b7 <the service's date>" in Converted history;
    // pressed again (more read, a sermon switched off, the show edited in between) it UPDATES that show
    // instead of making another:
    //   * each slide carries which sermon / chapter it came from and which paragraphs (fill.historyKey /
    //     historyParts \u2014 ShowConverter keeps them in the file),
    //   * a sermon whose paragraphs are unchanged keeps its slides AS THEY ARE in the show (your edits stay),
    //   * a sermon with more or other paragraphs gets fresh slides; a new sermon is added at the end; one
    //     switched off goes,
    //   * slides you added yourself stay where they were, and the other tab's slides are never touched.
    // Nothing opens by itself (so an unsaved show on the Edit canvas is never interrupted): a notice says
    // what changed and carries "Open".
    // THE SHOW IS NAMED BY WHAT IS IN IT: its sermons and chapters, in order, then the service day \u2014
    // "50-0813E - God Revealing Himself To His People \u00b7 Genesis 1 \u2014 Fri 27 Nov 2026" (the first two and "+N more"
    // past three). Every slide carries its group's label (fill.historyLabel), so the name covers BOTH tabs' groups,
    // whichever tab pressed Make show. The DAY is what identifies the show to update ("\u2014 <day>" at the end), so
    // the name can follow the content: an update renames it. (It was "Reads \u00b7 <day>", which said nothing of it.)
    function readsShowDayLabel() {
        const day = root.effectiveDay
        if (day === "all")
            return qsTr("All dates")
        const start = day === "today" ? root.serviceStart(Date.now()) : Number(day)
        return Qt.formatDate(new Date(start), "ddd d MMM yyyy")
    }
    function readsShowNameFor(dayLabel, slides) {
        const labels = []
        for (const s of (slides || [])) {
            const fill = s.fill || {}
            let label = String(fill.historyLabel ?? "").trim()
            // (a slide made before the label was carried: its own reference, without the verse / paragraph —
            // "Genesis 1:1-3" -> "Genesis 1", "50-0813E - … People 45" -> "50-0813E - … People")
            if (label === "" && String(fill.historyKey ?? "") !== "") {
                const ref = String(s.ref ?? "").trim()
                label = String(s.contentType ?? "") === "scripture"
                    ? ref.replace(/:[\d\-–,\s]+$/, "")                  // the verses go, the chapter stays
                    : ref.replace(/\s+\d+([\-–,\s]+\d+)*$/, "")         // the paragraph numbers go
            }
            if (label !== "" && labels.indexOf(label) < 0)
                labels.push(label)
        }
        const what = labels.length === 0 ? qsTr("Reads")
                   : labels.length <= 3 ? labels.join(" \u00b7 ")
                   : qsTr("%1 +%2 more").arg(labels.slice(0, 2).join(" \u00b7 ")).arg(labels.length - 2)
        return what + " \u2014 " + dayLabel
    }
    // Is `name` the converted show of this day? (the old "Reads \u00b7 <day>" names too, so they are updated and renamed)
    function isReadsShowOf(name, dayLabel) {
        const n = String(name)
        return n.endsWith(" \u2014 " + dayLabel) || n === "Reads \u00b7 " + dayLabel
    }
    function buildShowFromReads() {
        if (!root.canBuildShow)
            return
        const tab = String(root.adapter.contentType ?? "")
        const groups = []
        for (const row of root.sectionRows) {
            if (row.number !== undefined || !root.sermonPicked(row.key))
                continue
            const numbers = root.pickedNumbersOf(row)
            if (numbers.length === 0)
                continue
            // EACH PARAGRAPH / VERSE THAT WAS READ IS ITS OWN SLIDE (or slides, when the tab's own max words splits a
            // long one) — never several read pieces folded onto one slide ("Genesis 1:1-3"): the show represents
            // what was read, piece by piece. The Shows tab's max words then divides any long one further.
            // ONE READ OF THE SERMON, one template cut: the adapter hands back each number's slides in its own
            // group (`slidesEach`). Calling slides() once per paragraph re-read the whole sermon (a copy of its
            // verses, a copy of the book index, three citation lookups) and re-cut the template per paragraph.
            const made = []
            const groupsOf = root.adapter.slidesEach
                  ? (root.adapter.slidesEach(root.sourceId, String(row.bookId), Number(row.chapter), numbers) || [])
                  : numbers.map((n) => ({ number: n,
                                          slides: root.adapter.slides(root.sourceId, String(row.bookId),
                                                                      Number(row.chapter), [n]) || [] }))
            for (const g of groupsOf)
                for (const s of (g.slides || []))
                    made.push(s)
            if (made.length === 0)
                continue
            const key = tab + ":" + String(row.bookId) + ":" + String(row.chapter)
            const parts = HistoryWindow.partsLabel(numbers)
            const label = String(row.citation ?? "")   // what the show's name calls this group
            groups.push({ key: key, parts: parts, slides: made.map((s) => {
                const tagged = Object.assign({}, s)
                // (historyForm "each": one slide per read piece — a group made before that is rebuilt once)
                tagged.fill = Object.assign({}, s.fill || {}, { historyKey: key, historyParts: parts,
                                                                historyLabel: label, historyForm: "each" })
                return tagged
            }) })
        }
        if (groups.length === 0) {
            EventBus.notify(qsTr("Nothing is switched on in Speaker Ref to make a show from."), "info", qsTr("Speaker Ref"))
            return
        }
        // "Converted history": the Shows tab's fixed row under Unlabeled (VGRPresenterMainScreen's
        // convertedCategory). A folder name in the library, kept untranslated so a language change does not
        // start a second one beside the first.
        const category = "Converted history"
        if (ShowService.libraryCategories.indexOf(category) < 0)
            ShowService.createLibraryCategory(category)
        const day = root.readsShowDayLabel()
        const existing = ShowService.libraryShowsIn(category).find((s) => root.isReadsShowOf(String(s.name), day))
        if (!existing) {
            const slides = []
            for (const g of groups)
                for (const s of g.slides)
                    slides.push(s)
            const name = root.readsShowNameFor(day, slides)
            const path = ShowService.newLibraryShowPath(category, name)
            if (path === "") {
                EventBus.notify(qsTr("The show could not be given a place in the library."), "warning", qsTr("Speaker Ref"))
                return
            }
            root.writeReadsShow({ name: name, slides: slides }, path, name,
                                qsTr("made with %n sermon(s)", "", groups.length), false)
            return
        }
        const name = String(existing.name)
        const path = String(existing.path)
        // The show is open on the Edit canvas with changes not on disk yet: those go to the file first,
        // and the update runs once they are there (it then reads the show WITH them).
        if (ShowService.showPath === path && ShowService.showDirty) {
            const token = ShowService.saveCurrentShow(path, true)
            if (token > 0) {
                const jobs = Object.assign({}, root.showBuildJobs)
                jobs[token] = { kind: "saveThenUpsert" }
                root.showBuildJobs = jobs
                return
            }
        }
        root.upsertReadsShow(path, name, groups)
    }
    // A show not read yet (peekShow answers "pending" until its file is read in the background) waits for the read,
    // then the update runs — it used to stop at once with "could not be read".
    property var pendingUpsert: null
    Connections {
        target: ShowService
        enabled: root.pendingUpsert !== null
        function onPeekRevisionChanged() {
            const job = root.pendingUpsert
            const peek = job ? ShowService.peekShow(job.path) : null
            if (!job || (peek && peek.pending))
                return
            root.pendingUpsert = null
            root.upsertReadsShow(job.path, job.name, job.groups)
        }
    }
    function upsertReadsShow(path, name, groups) {
        const peek = ShowService.peekShow(path)
        if (peek && peek.pending) {
            root.pendingUpsert = { path: path, name: name, groups: groups }
            return
        }
        if (!peek || !peek.ok || !peek.show) {
            EventBus.notify(qsTr("\u201c%1\u201d could not be read to update it.").arg(name), "warning", qsTr("Speaker Ref"))
            return
        }
        const tab = String(root.adapter.contentType ?? "")
        const mine = (key) => String(key).indexOf(tab + ":") === 0
        // The show as it is: its tagged groups in order, and the untagged slides (yours) after each.
        const order = []
        const tagged = {}
        const after = { "": [] }
        let current = ""
        for (const s of (peek.show.slides || [])) {
            const key = String((s.fill || {}).historyKey ?? "")
            if (key !== "") {
                if (!tagged[key]) {
                    tagged[key] = { parts: String((s.fill || {}).historyParts ?? ""), slides: [] }
                    order.push(key)
                    after[key] = []
                }
                tagged[key].slides.push(s)
                current = key
            } else {
                after[current].push(s)
            }
        }
        const wanted = {}
        for (const g of groups)
            wanted[g.key] = g
        let added = 0, updated = 0, removed = 0
        const out = after[""].slice()
        for (const key of order) {
            if (mine(key)) {
                const g = wanted[key]
                if (!g) {
                    ++removed                                   // switched off: its slides go, yours stay
                } else if (g.parts === tagged[key].parts
                           && tagged[key].slides.every((s) => String((s.fill || {}).historyForm ?? "") === "each")) {
                    for (const s of tagged[key].slides) out.push(s)   // unchanged: kept as edited
                } else {
                    for (const s of g.slides) out.push(s)             // more / other paragraphs: fresh slides
                    ++updated
                }
            } else {
                for (const s of tagged[key].slides) out.push(s)       // the other tab's: never touched
            }
            for (const s of after[key]) out.push(s)
        }
        for (const g of groups) {
            if (tagged[g.key])
                continue
            for (const s of g.slides) out.push(s)
            ++added
        }
        // The name follows what the show holds now (both tabs' groups): an update renames it when that changed.
        const newName = root.readsShowNameFor(root.readsShowDayLabel(), out)
        if (added + updated + removed === 0) {
            const finalPath = newName !== name ? root.renameReadsShow(path, newName) : path
            root.notifyReadsShow(finalPath, qsTr("\u201c%1\u201d is already up to date.").arg(newName))
            return
        }
        const parts = []
        if (added > 0) parts.push(qsTr("%n added", "", added))
        if (updated > 0) parts.push(qsTr("%n updated", "", updated))
        if (removed > 0) parts.push(qsTr("%n removed", "", removed))
        root.writeReadsShow(Object.assign({}, peek.show, { slides: out }), path, newName, parts.join(", "),
                            ShowService.showPath === path, newName !== name)
    }
    // Renames the converted show (its stored name and its file); answers its path afterwards.
    function renameReadsShow(path, newName) {
        const renamed = ShowService.renameShow(path, newName)
        if (renamed === "")
            return path   // (the toast says why; the show keeps its old name)
        // The show open on the Edit canvas was the one renamed: it is opened again under its new file.
        if (ShowService.showPath === path)
            ShowService.openShowFile(renamed)
        return renamed
    }
    function writeReadsShow(show, path, name, summary, reopen, rename) {
        const token = ShowService.writeShowFile(show, path)
        if (!(token > 0)) {
            EventBus.notify(qsTr("The show could not be built."), "warning", qsTr("Speaker Ref"))
            return
        }
        const jobs = Object.assign({}, root.showBuildJobs)
        jobs[token] = { kind: "write", path: path, name: name, summary: summary, reopen: reopen, rename: rename === true }
        root.showBuildJobs = jobs
    }
    // Says what happened, with "Open" to put the show on the Edit canvas (through the usual unsaved guard).
    function notifyReadsShow(path, text) {
        const actionId = "history.readsShow.open." + Date.now()
        NotificationCenter.registerAction(actionId, function () { root.dynamicShowBuilt(String(path)) })
        EventBus.notify(text, "info", qsTr("Speaker Ref"), "history.readsShow", "",
                        ({ id: actionId, label: qsTr("Open") }))
    }
    // The writes are document jobs (off the interface thread).
    Connections {
        target: ShowService
        function onDocumentJobFinished(token, kind, ok, error, payload) {
            void kind
            void payload
            const job = root.showBuildJobs[token]
            if (job === undefined)
                return
            const jobs = Object.assign({}, root.showBuildJobs)
            delete jobs[token]
            root.showBuildJobs = jobs
            if (!ok) {
                EventBus.notify(qsTr("The show could not be built: %1").arg(String(error)), "error", qsTr("Speaker Ref"))
                return
            }
            if (job.kind === "saveThenUpsert") {
                root.buildShowFromReads()   // the open show's edits are on disk now: update from them
                return
            }
            // The show open on the Edit canvas was the one updated: it is read again from its file.
            if (job.reopen && ShowService.showPath === job.path)
                ShowService.openShowFile(job.path)
            // ...and named after what it holds now (renaming reopens it under its new file when it is open).
            const finalPath = job.rename ? root.renameReadsShow(job.path, job.name) : job.path
            root.notifyReadsShow(finalPath, qsTr("\u201c%1\u201d in Converted history: %2.").arg(job.name).arg(job.summary))
        }
    }

    // The star behind Favourite. A tab whose adapter offers no record writes none.
    readonly property bool canFavourite: !!(root.adapter && root.adapter.setFavourite && root.adapter.isFavourite)
    function sermonIsFavourite(bookId, chapter) {
        return root.canFavourite
                ? root.adapter.isFavourite(String(bookId), Number(chapter)) === true : false
    }
    function toggleSermonFavourite(bookId, chapter) {
        if (!root.canFavourite)
            return
        root.adapter.setFavourite(String(bookId), Number(chapter),
                                  !root.sermonIsFavourite(bookId, chapter))
    }
    // FAVOURITE PARAGRAPHS (the star beside the pencil): one picked piece, with the words-per-slide
    // it is cut at and the start of its own text, so the Favourite section reopens exactly it.
    readonly property bool canFavouriteParts: !!(root.adapter && root.adapter.setPartFavourite
                                                  && root.adapter.isPartFavourite)
    function partIsFavourite(number, partIndex) {
        root.userRevision
        return root.canFavouriteParts && !!root.book
                && root.adapter.isPartFavourite(String(root.book.id), Number(root.chapterNumber),
                                                Number(number), Number(partIndex)) === true
    }
    function currentWordsPerSlide() {
        const prefix = root.adapter ? String(root.adapter.optionsPrefix || "") : ""
        const v = Number(root.options[prefix + ".wordsPerSlide"])
        return v > 0 ? v : 40
    }
    function togglePartFavourite(number, partIndex, text) {
        if (!root.canFavouriteParts || !root.book)
            return
        root.adapter.setPartFavourite(String(root.book.id), Number(root.chapterNumber), Number(number),
                                      Number(partIndex), root.currentWordsPerSlide(), String(text || ""),
                                      !root.partIsFavourite(number, partIndex))
    }
    // Open a starred paragraph: put its words-per-slide back first (the pieces a long paragraph is
    // cut into depend on it), then go to the sermon and select the piece whose text matches.
    // WORDS-PER-SLIDE, PUT BACK. Opening a favourite borrows the setting it was starred at; the
    // value the reader had is kept here and restored the moment they go back to Sermons (the
    // browse section) — unless they changed the setting themselves in the meantime, in which
    // case their choice stands.
    property int wordsBeforeFavourite: -1
    property int wordsAppliedByFavourite: -1
    function restoreWordsPerSlide() {
        if (root.wordsBeforeFavourite <= 0)
            return
        const prefix = root.adapter ? String(root.adapter.optionsPrefix || "") : ""
        if (prefix !== "" && root.currentWordsPerSlide() === root.wordsAppliedByFavourite)
            SettingsService.setValue(prefix + ".wordsPerSlide", root.wordsBeforeFavourite)
        root.wordsBeforeFavourite = -1
        root.wordsAppliedByFavourite = -1
    }
    onActiveSectionChanged: {
        if (root.showingSermons)
            root.restoreWordsPerSlide()
    }
    function openFavouritePart(row) {
        if (!row || !root.canFavouriteParts)
            return
        const prefix = String(root.adapter.optionsPrefix || "")
        const words = Number(row.words)
        if (words > 0 && words !== root.currentWordsPerSlide() && prefix !== "") {
            // Remember what the reader had — once, however many favourites are opened in a row.
            if (root.wordsBeforeFavourite <= 0)
                root.wordsBeforeFavourite = root.currentWordsPerSlide()
            root.wordsAppliedByFavourite = words
            SettingsService.setValue(prefix + ".wordsPerSlide", words)
        }
        root.column = 2
        root.goTo({ bookId: String(row.bookId), chapter: Number(row.chapter),
                    verseStart: Number(row.number), verseEnd: Number(row.number),
                    matchText: String(row.text || "").split(/\s+/).slice(0, 12).join(" ") })
        root.noteSermonUsed(row.bookId, row.chapter)
        Qt.callLater(root.revealSectionSermon)
    }
    // One use of a sermon — what History and Frequently used read. Deferred: the write
    // re-reads the tab's settings, and that must not land inside the click (or the go-live)
    // that recorded it, or the lists would rebuild under its feet.
    function noteSermonUsed(bookId, chapter) {
        const id = String(bookId)
        const n = Number(chapter)
        if (!(root.adapter && root.adapter.noteUsed) || id === "" || !(n > 0))
            return
        root.queueRecordNote("use:" + id + ":" + n, function () {
            if (root.adapter && root.adapter.noteUsed)
                root.adapter.noteUsed(id, n)
        })
    }
    // THE RECORD WAITS FOR THE SLIDE. A use or a read changes the tab's record, and every list that
    // cites it (the rail's badges, History, its day picker, the stars) is asked again. Run inside the
    // go-live — or on the very next turn of the event loop (Qt.callLater) — that work sits between the
    // press and the frame that shows the new slide. So the notes are queued and written together once
    // the output has drawn: one batch per burst of presses, the same note only once per batch.
    property var pendingRecordNotes: ({})
    property var pendingReadNumbers: ({})   // "read:<book>:<chapter>" -> the numbers the burst has read so far
    function queueRecordNote(key, write) {
        const next = root.pendingRecordNotes
        next[key] = write                       // a later note of the same kind replaces the earlier one
        root.pendingRecordNotes = next
        if (!recordNotesTimer.running)
            recordNotesTimer.start()            // not restarted: a long walk still writes as it goes
    }
    Timer {
        id: recordNotesTimer
        interval: 450
        onTriggered: {
            const notes = root.pendingRecordNotes
            root.pendingRecordNotes = ({})
            for (const key in notes)
                notes[key]()
        }
    }
    // THE PARAGRAPHS READ: what has been picked on the open sermon is what the reader has
    // been through there — a single paragraph, a jumpy "1, 15, 16", or a stretch 23–30 (the
    // tab keeps them as runs, so a stretch is one entry; see readparts). Deferred like
    // noteSermonUsed: the write re-publishes the rail, which must not land inside the pick.
    // READ = WENT ON AIR. A pick alone is not a read: opening a sermon selects its first paragraph, and
    // typing "253" passes through 2 and 25 on the way — all of which used to be recorded. Only a
    // selection that is ON AIR (this tab's passage is the live one) is written; the on-air change below
    // calls this again, so a double-click or a single-click-live records the moment it lands.
    // The sermon / chapter whose USE was noted for the current time on air ("<book>:<chapter>"; "" = off air).
    property string usedOnAirKey: ""
    function notePartsRead() {
        const ad = root.adapter
        if (!LiveOutputService.live)
            root.usedOnAirKey = ""     // off air: the next go-live is a new use
        if (!(ad && ad.notePartsRead) || !root.book || root.selected.length === 0)
            return
        const ref = root.lineStepOwnerRef !== "" ? root.lineStepOwnerRef : root.referenceText
        if (!LiveOutputService.live || !(ad.liveIsOurs && (ad.liveIsOurs(ref) || ad.liveIsOurs(root.referenceText))))
            return
        const id = String(root.book.id)
        const n = Number(root.chapterNumber)
        if (id === "" || !(n > 0))
            return
        // ON AIR = USED (History, Frequently used). Noted HERE, where every way of going live meets — the ▶ button,
        // Enter, a double-click on a paragraph, a single click with "click to go live", a ‹ › step into the next
        // sermon. The double-click and single-click paths (pickRow → stageOutputPart) never called playPicked, so a
        // service run that way recorded its reads and not one use: History and Frequently used stayed empty (the
        // installed app's reader files: "read" filled, "usage":{} in both tabs). Once per sermon per time on air —
        // a walk's every step lands here too, and must not count as forty uses.
        const useKey = id + ":" + n
        if (useKey !== root.usedOnAirKey) {
            root.usedOnAirKey = useKey
            root.noteSermonUsed(id, n)
        }
        const numbers = root.selected.slice()
        // ONE NOTE PER SERMON, not one per selection: a walk's steps land inside the same 450 ms window, and a
        // note keyed by the selection made every step its own record write — a 30-step walk then ran 30
        // whole-record saves back to back in a single timer tick, because the batch only dedupes by key. The
        // key is the sermon, and each step's numbers are merged into the note that is still waiting.
        const key = "read:" + id + ":" + n
        const seen = root.pendingReadNumbers
        const merged = Array.from(new Set((seen[key] || []).concat(numbers))).sort((a, b) => a - b)
        root.pendingReadNumbers = Object.assign({}, seen, { [key]: merged })
        root.queueRecordNote(key, function () {
            const held = root.pendingReadNumbers[key] || []
            const next = Object.assign({}, root.pendingReadNumbers)
            delete next[key]
            root.pendingReadNumbers = next
            if (root.adapter && root.adapter.notePartsRead)
                root.adapter.notePartsRead(id, n, held)
        })
    }
    // Where the passage on screen sits in the open section's list (-1 when it is not there).
    function sectionSermonIndex() {
        const rows = root.sectionRows
        for (let i = 0; i < rows.length; ++i)
            if (root.book && String(rows[i].bookId) === String(root.book.id)
                    && Number(rows[i].chapter) === Number(root.chapterNumber))
                return i
        return -1
    }
    // A row of a section's own list: the sermon opens in the columns as if it had
    // been picked from the years + sermons pair.
    function openSermonRow(row) {
        if (!row)
            return
        const bi = root.books.findIndex((b) => String(b.id) === String(row.bookId))
        if (bi < 0)
            return
        root.column = 1
        root.openBook(bi, Number(row.chapter))
        root.noteSermonUsed(row.bookId, row.chapter)
        root.contentPicked()
        Qt.callLater(root.revealSectionSermon)
    }
    // Keep the open sermon in view in the section's list (the rows are a plain Column,
    // so it is the flickable that is moved).
    function revealSectionSermon() {
        const i = root.sectionSermonIndex()
        if (i < 0 || i >= root.sectionRows.length || !sectionList || sectionList.children.length <= i)
            return
        const item = sectionList.children[i]
        if (!item || !sectionFlick)
            return
        const top = item.y
        if (top < sectionFlick.contentY || top + item.height > sectionFlick.contentY + sectionFlick.height - 8)
            sectionFlick.contentY = Math.max(0, Math.min(top - sectionFlick.height / 2 + item.height / 2,
                                                         sectionFlick.contentHeight - sectionFlick.height))
    }

    // ---- User data (notes & highlights, docs/specs/24 §User Data) -----------
    property int userRevision: 0
    readonly property var userApi: (root.adapter && root.adapter.userData) ? root.adapter.userData : null
    readonly property bool hasUserData: !!(root.userApi && root.userApi.chapterUserData && root.userApi.notes)
    readonly property var chapterMarks: {
        root.userRevision
        if (!root.hasUserData || !root.book)
            return ({}).valueOf()
        return root.userApi.chapterUserData(root.sourceId, root.book.id, root.chapterNumber) || ({}).valueOf()
    }
    function markFor(v) {
        const m = root.chapterMarks[String(v)]
        return m ? m : ({}).valueOf()
    }
    property bool notesOpen: false
    property var notesRows: []
    // The verse whose note editor is open (0 = none) — the editor is an inline
    // row under its verse; one at a time.
    property int noteVerse: 0
    // Where we are, as one string: leaving the chapter closes an open note editor.
    readonly property string chapterStamp: root.sourceId + "|" + (root.book ? root.book.id : "") + "|" + root.chapterNumber
    onChapterStampChanged: root.noteVerse = 0

    function refOfVerse(v) { return root.book ? root.adapter.reference(root.book.name, root.chapterNumber, [v]) : "" }

    function refreshNotesRows() {
        root.notesRows = root.hasUserData ? root.userApi.notes(root.sourceId) : []
    }

    function toggleHighlight(v) {
        if (!root.hasUserData || !root.book)
            return
        // The engine's SetHighlight is idempotent — write the inverted state
        // straight from the batched map, no read-then-write race window.
        root.userApi.setHighlighted(root.sourceId, root.refOfVerse(v), !root.markFor(v).highlight)
    }

    // ---- HIGHLIGHTS: what was dragged over on the centre preview goes into the rail's Highlights list --------------
    // The centre page marks the words; these say which verses / paragraphs of the open chapter hold them, and put
    // those into Highlights or take them out (see centerPreviewFrame).
    function verseText(number) {
        const v = root.chapterVerses.find((row) => Number(row.number) === Number(number))
        return v ? String(v.text).replace(/\s*\n+\s*/g, " ") : ""
    }
    // [numbers] holding the mark { before, words, after }. A stretch over a verse's end holds both verses.
    function versesWith(mark) {
        if (!mark || !root.book)
            return []
        const words = String(mark.words).toLowerCase()
        const within = []
        const across = []
        for (const row of root.chapterVerses) {
            const n = Number(row.number)
            const text = root.verseText(n).toLowerCase()
            if (text === "" || within.indexOf(n) >= 0 || across.indexOf(n) >= 0)
                continue
            if (KeptMarks.rangeIn(text, mark)[1] > 0) {
                within.push(n)
                continue
            }
            let over = words.indexOf(text) >= 0
            for (let k = Math.min(text.length, words.length) - 1; !over && k >= 8; --k)
                over = words.startsWith(text.slice(-k)) || words.endsWith(text.slice(0, k))
            if (over)
                across.push(n)
        }
        if (within.length === 0)
            return across
        // (the same words in two places: the one at or after the picked verse is the one being read)
        const from = root.selected.length > 0 ? Number(root.selected[0]) : 0
        const next = within.find((n) => n >= from)
        return [next !== undefined ? next : within[0]]
    }
    function versesHighlighted(numbers) {
        return numbers.length > 0 && numbers.every((n) => root.markFor(n).highlight === true)
    }
    // Words taken off by a double-click: a verse / paragraph left with none of its words marked leaves Highlights
    // too (or marking them again offered "Remove highlight" for words no longer marked).
    function unhighlightUnmarked(removed, remaining) {
        const still = []
        for (const mark of remaining)
            for (const n of root.versesWith(mark))
                still.push(n)
        const gone = []
        for (const mark of removed)
            for (const n of root.versesWith(mark))
                if (still.indexOf(n) < 0 && gone.indexOf(n) < 0 && root.markFor(n).highlight === true)
                    gone.push(n)
        root.setVersesHighlighted(gone, false)
    }
    function setVersesHighlighted(numbers, on) {
        if (!root.hasUserData || !root.book)
            return
        for (const n of numbers)
            root.userApi.setHighlighted(root.sourceId, root.refOfVerse(n), on)
    }
    function removeHighlightRow(row) {
        const book = root.books.find((b) => String(b.id) === String(row.bookId))
        if (!root.hasUserData || !book)
            return
        for (let n = Number(row.number); n <= Number(row.verseEnd); ++n)
            root.userApi.setHighlighted(root.sourceId, root.adapter.reference(book.name, Number(row.chapter), [n]), false)
    }

    function openNoteEditor(v) {
        if (!root.hasUserData || !root.book)
            return
        root.noteVerse = v
        if (root.notesOpen)
            root.refreshNotesRows()
    }

    function saveNoteDraft(draft) {
        if (!root.hasUserData || root.noteVerse <= 0) {
            root.noteVerse = 0
            return
        }
        root.userApi.setNote(root.sourceId, root.refOfVerse(root.noteVerse), draft)
        if (root.notesOpen)
            root.refreshNotesRows()
        root.noteVerse = 0
    }

    // A drawer row was clicked: open the passage the note sits on and pick its paragraph.
    function jumpToNote(n) {
        if (!n)
            return
        root.goTo({ bookId: n.bookId, chapter: n.chapter, verseStart: n.verse, verseEnd: n.verse })
        root.notesOpen = false
    }

    // The wrapper bumps its adapter's userDataRevision when the service signals
    // a note/highlight landing; every per-row re-read hangs off userRevision.
    // Coalesced: a batch of record notes (a use and a read) signals once per note, and each bump
    // re-asks every binding below — one bump per event-loop turn is enough.
    Connections {
        target: root.adapter
        function onUserDataRevisionChanged() { Qt.callLater(root.bumpUserRevision) }
    }
    function bumpUserRevision() {
        root.userRevision++
        if (root.notesOpen)
            root.refreshNotesRows()
    }
    // A GO-LIVE moves only these (the service's usesChanged / readsChanged — kept apart from userRevision
    // so a go-live does not re-ask the stars, the notes and highlights, or the rail's badges):
    //   useRevision  — a passage used: the order of History / Frequently used (and History by day);
    //   railRevision — a passage used for the FIRST time: the rail's counts;
    //   readRevision — paragraphs / verses read or switched: History's read labels, chips and Auto.
    // userRevision (the record landing, a star, a note) still re-asks everything, these included.
    property int useRevision: 0
    property int railRevision: 0
    property int readRevision: 0
    Connections {
        target: root.adapter
        ignoreUnknownSignals: true
        function onUseRevisionChanged() { Qt.callLater(root.bumpUseRevision) }
        function onRailRevisionChanged() { Qt.callLater(root.bumpRailRevision) }
        function onReadRevisionChanged() { Qt.callLater(root.bumpReadRevision) }
    }
    function bumpUseRevision() { root.useRevision++ }
    function bumpRailRevision() { root.railRevision++ }
    function bumpReadRevision() {
        root.readRevision++
        if (root.autoPush)
            autoSyncTimer.restart()   // a paragraph read changes what the variable names
    }

    readonly property var book: root.books.length > root.bookIndex ? root.books[root.bookIndex] : null
    readonly property var sources: {
        root.engineRevision   // re-checked whenever the engine's side changes (e.g. a folder import just finished)
        return root.adapter ? root.adapter.sources() : []
    }
    readonly property var currentSource: {
        for (let i = 0; i < root.sources.length; ++i)
            if (root.sources[i].id === root.sourceId)
                return root.sources[i]
        return null
    }
    readonly property string referenceText: root.book ? root.adapter.reference(root.book.name, root.chapterNumber, root.selected) : ""
    readonly property var preview: {
        root.engineRevision
        return root.book ? root.adapter.preview(root.sourceId, root.book.id, root.chapterNumber, root.selected) : { blocks: [], background: "", reference: "", hasValues: true, slideCount: 0, slides: [] }
    }
    property int previewSlideIndex: 0
    readonly property var previewSlides: root.preview.slides || []
    readonly property var previewSlideParts: {
        const slides = root.previewSlides
        if (slides.length === 0)
            return []
        return slides[Math.max(0, Math.min(root.previewSlideIndex, slides.length - 1))].parts || []
    }
    function rowIsActive(number, partIndex, isSplit) {
        if (root.selected.indexOf(number) < 0)
            return false
        if (!isSplit)
            return true
        for (const part of root.previewSlideParts)
            if (Number(part.number) === number && Number(part.partIndex ?? 0) === partIndex)
                return true
        return false
    }

    function selfTestListState() {
        return "contentY=" + versesFlick.contentY.toFixed(0) + " of " + versesFlick.contentHeight.toFixed(0)
            + " viewH=" + versesFlick.height.toFixed(0) + " selected=" + JSON.stringify(root.selected)
    }
    // HARNESS: a real row double-click — the click (activated), then the double-click (opened).
    function selfTestDoubleClickRow(index) {
        if (index === 0) {
            versesFlick.positionViewAtBeginning()   // the first row on screen, as the operator sees it
            versesFlick.forceLayout()
        }
        const row = versesFlick.itemAtIndex(index)
        EngineBridge.log("info", "ListMove", "harness double-click row index=" + index
                         + " found=" + (row !== null && row !== undefined)
                         + " contentY=" + versesFlick.contentY.toFixed(0))
        if (!row)
            return false
        row.rowSource.activated(0)
        row.rowSource.opened()
        return true
    }

    // select a row the way a click does, without staging it (Enter then plays the selection).
    function selfTestSelectRow(index) {
        const row = versesFlick.itemAtIndex(index)
        if (!row)
            return false
        const n = Number(row.verseNumber)
        root.selectVerse(n, false, false)
        return true
    }

    // HARNESS: a real single click on a row (the click only — what a finger does while something is on air).
    function selfTestClickRow(index) {
        const row = versesFlick.itemAtIndex(index)
        if (!row)
            return false
        row.rowSource.activated(0)
        return true
    }

    // THE VERSE LIST'S TOP IS ITS originY, NOT 0. A ListView moves its origin as rows are measured (after a jump, or while
    // hidden), and the top then sits at a negative position — a scroll clamped to "0 .. height" landed verse 1 on the END of
    // the chapter (taking a show's slide, or the centre page following a pick, "scrolled Scripture to the end").
    function listEndY() {
        return versesFlick.originY + Math.max(0, versesFlick.contentHeight - versesFlick.height)
    }
    function clampListY(y) {
        return Math.max(versesFlick.originY, Math.min(root.listEndY(), y))
    }
    function revealRow(index) {
        if (index < 0 || index >= root.mainRows.length)
            return
        Qt.callLater(function () {
            const row = versesFlick.itemAtIndex(index)
            const last = index === root.mainRows.length - 1
            // A ROW THAT IS ALREADY ON SCREEN IS NOT WORTH A JUMP — while there are rows BELOW it to fill the
            // rest of the view. The selector just moves down the list.
            if (row && !last && root.rowFullyVisible(row))
                return
            // AT THE END OF THE LIST THE ROWS FILL THE VIEW. Pinning a late row to the TOP (what Beginning
            // asks for) dragged the list past its last row and left the pane's bottom empty, and simply not
            // moving left the same empty band under the last row — "there is still space that should have been
            // occupied". The position is the row's own top, CLAMPED to the list's end, so the last rows come up
            // to the bottom edge and every row of the view is a row.
            if (row) {
                versesFlick.contentY = last ? root.listEndY() : root.clampListY(row.y)
            } else {
                versesFlick.positionViewAtIndex(index, ListView.Beginning)
                Qt.callLater(function () {
                    const endY = root.listEndY()
                    if (versesFlick.contentY > endY)
                        versesFlick.contentY = endY
                })
            }
            root.followedRowIndex = index
        })
    }

    function revealRowCentered(index) {
        if (index < 0 || index >= root.mainRows.length)
            return
        Qt.callLater(function () { versesFlick.positionViewAtIndex(index, ListView.Center) })
    }

    property int followedRowIndex: -1
    function rowFullyVisible(row) {
        if (!row)
            return false
        const pad = 6
        return row.y - pad >= versesFlick.contentY
            && row.y + row.height + pad <= versesFlick.contentY + versesFlick.height
    }
    function centerRow(number, partIndex, force) {
        Qt.callLater(function () {
            const index = root.rowIndexForPart(number, partIndex ?? 0)
            if (index < 0)
                return
            const row = versesFlick.itemAtIndex(index)
            if (row && root.rowFullyVisible(row)) {
                root.followedRowIndex = index
                return          // already fully on screen: do not move the list
            }
            if (force !== true) {
                const previous = root.followedRowIndex >= 0
                    ? versesFlick.itemAtIndex(root.followedRowIndex) : null
                const tracking = root.followedRowIndex < 0
                    || centerRowScroll.running || root.rowFullyVisible(previous)
                if (!tracking)
                    return
            }
            if (row) {
                const targetY = root.clampListY(row.y + row.height / 2 - versesFlick.height / 2)
                centerRowScroll.to = targetY
                centerRowScroll.restart()
                root.followedRowIndex = index
                return
            }
            versesFlick.positionViewAtIndex(index, ListView.Center)
            root.followedRowIndex = index
        })
    }
    // THE SELECTOR STAYS IN VIEW. A change that re-cuts the rows (Max words, split,
    // verse numbers) rebuilds the list under the reader: the selection is still there but
    // the list can be left anywhere. Once the rows settle, bring the active row back if it
    // is off screen — never while the reader is scrolling the list themselves, and never
    // when it is already visible (so a manual scroll afterwards is left alone).
    property int settledRowCount: -1
    onMainRowsChanged: {
        if (root.mainRows.length === root.settledRowCount)
            return
        root.settledRowCount = root.mainRows.length
        keepSelectionTimer.restart()
    }
    Connections {
        target: LiveOutputService
        function onReadingWordBudgetChanged() { keepSelectionTimer.restart() }
        // The selection just went on air (a double-click, a single-click-live): that is a read.
        function onOnAirChanged() { root.notePartsRead() }
        function onLiveChanged() { root.notePartsRead() }
    }
    Timer {
        id: keepSelectionTimer
        interval: 150
        repeat: false
        onTriggered: root.keepSelectionInView()
    }
    function keepSelectionInView() {
        if (root.chapterLoading) {
            keepSelectionTimer.restart()    // the rows are still arriving
            return
        }
        if (root.selected.length === 0 || root.mainRows.length === 0
                || versesFlick.moving || versesFlick.dragging)
            return
        let index = -1
        for (let i = 0; i < root.mainRows.length; ++i) {
            const r = root.mainRows[i]
            if (root.rowIsActive(Number(r.number), Number(r.partIndex ?? 0), r.isSplit === true)) {
                index = i
                break
            }
        }
        if (index < 0)
            index = root.rowIndexFor(root.selected[0])
        if (index < 0)
            return
        const row = root.mainRows[index]
        root.followedRowIndex = -1          // the old index meant a different row list
        root.centerRow(row.number, row.partIndex ?? 0, true)
    }
    NumberAnimation {
        id: centerRowScroll
        target: versesFlick
        property: "contentY"
        duration: 220
        easing.type: Easing.InOutQuad
    }

    function revealRemembered(at, picked) {
        if (picked && picked.length > 0) {
            let index = root.mainRows.findIndex((row) => Number(row.number) === Number(picked[0])
                                                        && row.continuation !== true)
            if (index < 0 && at)
                index = root.mainRows.findIndex((row) => Number(row.number) === Number(at.number)
                                                            && Number(row.partIndex ?? 0) === Number(at.partIndex ?? 0))
            root.revealRowCentered(index)
            return
        }
        let index = -1
        if (at)
            index = root.mainRows.findIndex((row) => Number(row.number) === Number(at.number)
                                                        && Number(row.partIndex ?? 0) === Number(at.partIndex ?? 0))
        root.revealRow(index)
    }

    // ---- the rows did not survive the tab (the reported "the split disappears …
    function rowsHaveSplit() {
        for (const verse of root.chapterVerses)
            if (verse.split && verse.split.length > 0)
                return true
        return false
    }
    function refillIfStale() {
        if (!root.book || !root.adapter || root.chapterVerses.length === 0)
            return
        const p = String(root.adapter.optionsPrefix || "")
        const wantsSplit = root.options[p + ".splitLongVerses"] === true
        const stamp = String(root.book.id) + ":" + root.chapterNumber + "@" + root.fillSignature
        const signatureMoved = root.rowsFillSignature !== ""
                                && root.rowsFillSignature !== root.fillSignature
        const missing = wantsSplit && root.adapter.contentType === "table" && !root.rowsHaveSplit()
        if (!signatureMoved && !missing)
            return
        if (root.refillTriedFor === stamp)
            return
        root.refillTriedFor = stamp
        // ON AIR IN SLIDE MODE, THE NEW CUT GOES OUT TOO. The list and the preview re-cut with a new "Max words per
        // slide", but the part on air kept the old cut (30 words on air at a budget of 20) until something else
        // re-sent it — switching "Divide" off and on looked like the fix. The paragraph is re-sent from its first part
        // once the re-cut rows are in (see the restore below). Scroll mode needs nothing: the walk re-fits by itself.
        const airRef = root.lineStepOwnerRef !== "" ? root.lineStepOwnerRef : root.referenceText
        root.refillResendLive = LiveOutputService.live && !LiveOutputService.scrollMode
            && !!(root.adapter.liveIsOurs && root.adapter.liveIsOurs(airRef))
        root.restorePicked = root.selected.slice()
        root.restoreRow = root.topRowIdentity()
        root.openChapter(root.chapterNumber, false)
    }

    function rowIndexFor(number) {
        return root.mainRows.findIndex((row) => Number(row.number) === Number(number)
                                                 && row.continuation !== true)
    }
    function revealVerse(number) {
        root.revealRow(root.rowIndexFor(number))
    }

    // The row that shows one PIECE of a paragraph — the (paragraph, part) pair a
    // divided pick walks with ‹ › (4 -> 4-2 -> 4-3 are separate rows).
    function rowIndexForPart(number, partIndex) {
        return root.mainRows.findIndex((row) => Number(row.number) === Number(number)
                                                 && Number(row.partIndex ?? 0) === Number(partIndex))
    }

    // ---- the list's place, across a cut that lands behind the operator ---------
    function topRowIdentity() {
        if (root.mainRows.length === 0 || versesFlick.contentY <= 0)
            return null
        const at = versesFlick.indexAt(4, Math.round(versesFlick.contentY) + 4)
        if (at < 0 || at >= root.mainRows.length)
            return null
        const row = root.mainRows[at]
        return { number: Number(row.number), partIndex: Number(row.partIndex ?? 0) }
    }
    function restoreRowAnchor(anchor) {
        Qt.callLater(function () {
            const at = root.mainRows.findIndex((row) => Number(row.number) === anchor.number
                                                        && Number(row.partIndex ?? 0) === anchor.partIndex)
            if (at >= 0)
                versesFlick.positionViewAtIndex(at, ListView.Beginning)
        })
    }
    readonly property var currentPreviewSlide: root.previewSlides.length > 0
        ? root.previewSlides[Math.max(0, Math.min(root.previewSlideIndex, root.previewSlides.length - 1))]
        : null

    // ---- THE CENTRE PAGE (hover Play/Pause on the preview tile) ---------------------------
    // Play PUSHES this pane's preview frame to the middle column's CenterPreviewPage; Pause withdraws it (null).
    // The frame is a live object — its properties are bindings — so the page keeps showing whatever this pane's
    // preview shows, and a template or option change needs no new wiring. Any other tab that wants the same page
    // pushes the same four fields (see CenterPreviewPage's header); the host owns which one is up.
    property bool centerPreviewOpen: false
    readonly property var centerPreviewFrame: QtObject {
        readonly property var blocks: root.currentPreviewSlide ? root.currentPreviewSlide.blocks
                                                              : (root.preview ? root.preview.blocks : [])
        readonly property string background: (root.preview && root.preview.background !== undefined)
                                             ? String(root.preview.background) : "transparent"
        readonly property string readingStyleId: "reference-pane:"
            + (root.adapter && root.adapter.optionsPrefix ? String(root.adapter.optionsPrefix) : "")
        readonly property bool empty: root.selected.length === 0
        // The tab's own word for one picked piece (verse / paragraph), carried with the frame so the page needs no
        // per-tab knowledge; the pane's own tile hint reads the same property.
        readonly property string emptyText: (root.adapter && root.adapter.pickHint)
                                            ? String(root.adapter.pickHint) : qsTr("Pick a verse")
        // THE WHEEL ON THE CENTRE PAGE, in Slide mode: it browses the preview's slides and paragraphs without staging or
        // sending anything (browseStep).
        function step(direction) { root.browseStep(direction) }
        // ...and in Scroll mode the page scrolls the passage ITSELF — its own layout of these words, from the picked
        // paragraph — so nothing is staged, nothing reaches a tile or an output. `browseKey` changes when the pick does:
        // the page then starts over at the new one.
        readonly property string browseKey: root.referenceText + "|" + root.selected.join(",")
        // What decides how the page lays the passage out: the template shown and the fill options (not the selection).
        readonly property string layoutKey: root.fillSignature + "|" + root.effectiveTemplateId
        // The paragraph (verse) that begins at passage character `charOffset`: the selection moves to it (as it does when a
        // walk reads on — so the list's highlight, this pane's own preview and its reference follow), the list scrolls to
        // it, and its reference is returned for the page's label. The page ignores the change this makes to browseKey and
        // to the preview's blocks (it holds its own copy while it scrolls), so it does not start over.
        function browseFollow(charOffset, startChar) {
            if (!root.book || !root.adapter)
                return ""
            const piece = root.pieceAtChapterOffset(Number(charOffset))
            if (!piece)
                return ""
            // (first: the pane's own tile follows the same top line, at the same size — see syncTileScroll)
            root.browseLook = { start: Number(startChar ?? charOffset), top: Number(charOffset), number: Number(piece.number) }
            if (root.selected.length !== 1 || Number(root.selected[0]) !== Number(piece.number)) {
                root.selected = [piece.number]
                root.anchorVerse = piece.number
            }
            root.centerRow(piece.number, piece.partIndex ?? 0, true)
            return String(root.adapter.reference(root.book.name, root.chapterNumber, [Number(piece.number)]) || "")
        }
        // Is what this tab is reading the thing on air? (the page offers its Pointer only then)
        readonly property bool onAir: LiveOutputService.live && !!(root.adapter && root.adapter.liveIsOurs
            && root.adapter.liveIsOurs(root.lineStepOwnerRef !== "" ? root.lineStepOwnerRef : root.referenceText))
        // The name this tab's own walk is staged under (its reference label is only drawn while THAT walk is the shared one).
        readonly property string walkOwner: root.lineStepOwnerRef
        function browsePassage() {
            if (!root.book || root.selected.length === 0)
                return null
            const passage = root.chapterPassage()
            const first = Math.min.apply(null, root.selected.map((n) => Number(n)))
            const item = passage.items.find((it) => it.number === first && it.partIndex === 0)
                         || passage.items.find((it) => it.number === first)
            // `words`: the tab's Max words per slide — what the size is solved for, as for every Scroll surface
            const prefix = root.adapter && root.adapter.optionsPrefix ? String(root.adapter.optionsPrefix) : ""
            const words = Number(SettingsService.values[prefix + ".wordsPerSlide"] ?? 40)
            return { text: passage.text, start: item ? item.start : 0, words: words > 0 ? words : 40 }
        }
        // The page's Auto scroll: this tab's own speed, and its lines per press (what one ‹ › press moves).
        readonly property int autoScrollSecs: Number(SettingsService.values[
            (root.adapter && root.adapter.optionsPrefix ? String(root.adapter.optionsPrefix) : "") + ".autoScrollSecs"] ?? 4)
        readonly property int stepLines: Number(SettingsService.values[
            (root.adapter && root.adapter.optionsPrefix ? String(root.adapter.optionsPrefix) : "") + ".stepLines"] ?? 1)
        // The page's mode tag: Slide / Scroll, and a click switches it (this tab's own choice).
        readonly property bool scrollMode: LiveOutputService.scrollMode
        function toggleMode() { root.toggleScrollMode() }
        // The page's Highlight button (see versesWith).
        function versesWith(mark) { return root.hasUserData ? root.versesWith(mark) : [] }
        function versesHighlighted(numbers) { return root.versesHighlighted(numbers) }
        function setVersesHighlighted(numbers, on) { root.setVersesHighlighted(numbers, on) }
        function unhighlightUnmarked(removed, remaining) { root.unhighlightUnmarked(removed, remaining) }
    }
    // ---- THE PANE'S PREVIEW TILE IN SCROLL MODE ---------------------------------------------------------------------
    // It drew the picked paragraph as a SLIDE whatever the mode. In Scroll mode it shows what Scroll reads: the passage from
    // the picked paragraph, laid out by the same own scroll as the centre page (DesignPreview's browse — nothing staged),
    // and when the centre page is scrolling it sits on the same top line at the same size. When this tab's own walk is the
    // shared one, the tile shows that walk, as before.
    property var browseLook: null      // { start, top, number }: where the centre page's scroll is (see browseFollow)
    readonly property bool tileWalkIsOurs: {
        Deps.on(LiveOutputService.stagedRev, LiveOutputService.stagedValid, LiveOutputService.live)
        const owner = root.lineStepOwnerRef
        return LiveOutputService.scrollMode && LiveOutputService.readingBudgetFitActive === true
               && owner !== "" && String(LiveOutputService.readingSetName ?? "") === owner
               && (root.centerPreviewFrame.onAir === true || LiveOutputService.stagedIsOurs(owner))
    }
    function syncTileScroll() {
        if (!root.visible)
            return
        const source = (LiveOutputService.scrollMode && !root.tileWalkIsOurs && root.selected.length > 0)
            ? root.centerPreviewFrame.browsePassage() : null
        if (!source || String(source.text) === "") {
            paneScrollTile.endBrowse()
            return
        }
        const look = root.browseLook
        const followed = look !== null && root.selected.length === 1 && Number(root.selected[0]) === look.number
        const start = followed ? look.start : source.start
        const top = followed ? look.top : source.start
        if (!paneScrollTile.browseActive || paneScrollTile.browseSource !== source.text
                || paneScrollTile.browseStartChar !== start || paneScrollTile.browseWords !== source.words)
            paneScrollTile.beginBrowse(source.text, start, source.words)
        paneScrollTile.browseToChar(top)
        const piece = root.pieceAtChapterOffset(paneScrollTile.browseTopChar())
        paneScrollTile.browseLabel = piece
            ? String(root.adapter.reference(root.book.name, root.chapterNumber, [Number(piece.number)]) || "") : ""
    }

    signal centerPreviewRequested(var frame)   // the frame to show, or null to withdraw it
    // The operator PRESSED Play on the preview tile: whatever show / template is open in the middle is closed so this page
    // shows (the page was left behind it — remembered as open — and Play did nothing). Raising it on a tab switch does not
    // close anything: that item was opened on purpose.
    signal centerPreviewPlayed()
    // The operator CLICKED something here (a paragraph / verse row, a sermon / chapter, a search result): whatever
    // else is in the middle gives way to this tab's page.
    signal contentPicked()

    // The page is a mode the operator leaves up, like the columns above: each tab keeps its own answer in the
    // settings store, so coming back to the tab - or restarting - puts the page back without re-picking anything.
    // Only the ANSWER is stored; the frame is rebuilt from what is open, through the same preview the tile draws.
    readonly property string centerPreviewKey: (root.adapter && root.adapter.optionsPrefix)
        ? "session." + String(root.adapter.optionsPrefix) + "CenterPreview" : ""

    function toggleCenterPreview() {
        const open = !root.centerPreviewOpen
        EngineBridge.log("info", "CenterPreview",
                         (open ? "open" : "close") + " pressed pane=" + root.centerPreviewKey
                         + " picked=" + root.selected.length)
        if (root.centerPreviewKey !== "" && SettingsService.ready)
            SettingsService.setValue(root.centerPreviewKey, open)
        root.centerPreviewRequested(open ? root.centerPreviewFrame : null)
    }
    // The page belongs to its tab: on the way back in, and at startup, it is raised again if it was left up.
    // Off screen it is withdrawn (its Pause cannot be reached there) WITHOUT forgetting the answer.
    function syncCenterPreview() {
        if (root.centerPreviewKey === "" || !root.visible)
            return
        if (SettingsService.values[root.centerPreviewKey] !== true) {
            if (root.centerPreviewOpen)
                root.centerPreviewRequested(null)
            return
        }
        // NEVER OVER AN EMPTY FRAME. A fresh start reads the remembered reading place back asynchronously, so the
        // store can say "left up" before the tab has picked anything: the splash stays until there is a pick, and
        // the page is raised the moment one lands (onSelectedChanged asks again).
        if (root.selected.length === 0)
            return
        if (!root.centerPreviewOpen)
            root.centerPreviewRequested(root.centerPreviewFrame)
    }

    property var liveFlowSlide: null
    property string liveFlowSlideKey: ""
    function refreshLiveFlowSlide() {
        if (root.lineStepOwnerRef === "") {
            root.liveFlowSlideKey = ""
            root.liveFlowSlide = null
            return
        }
        if (LiveOutputService.live) {
            if (LiveOutputService.onAirTitle !== root.lineStepOwnerRef) {
                root.liveFlowSlideKey = ""
                root.liveFlowSlide = null
                return
            }
        } else if (!LiveOutputService.stagedIsOurs(root.lineStepOwnerRef)) {
            root.liveFlowSlideKey = ""
            root.liveFlowSlide = null
            return
        }
        const next = LiveOutputService.live ? LiveOutputService.onAirSlide
                                            : LiveOutputService.stagedSlide
        // The pick's identity, the live/staged state and the design's background —
        // everything the blocks were copied from except WHICH PAGE is current.
        // (the background is read from the slide itself, not as `next && next.background`: that pattern — a
        // QVariantMap picked by `?:`, then tested with `&&` and read — crashes Qt 6.12.1's qmlcachegen in its AOT
        // lookup validation, QQmlJSLookupSignaturesRecorder::cantDesync. A QVariantMap is never null, only empty.)
        const background = LiveOutputService.live ? LiveOutputService.onAirSlide.background
                                                  : LiveOutputService.stagedSlide.background
        const key = (LiveOutputService.live ? "live|" : "staged|")
            + root.lineStepOwnerRef + "|"
            + (background !== undefined ? String(background) : "")
        if (key === root.liveFlowSlideKey && root.liveFlowSlide !== null)
            return              // the same pick and design: keep the blocks painted
        root.liveFlowSlideKey = key
        root.liveFlowSlide = next
    }
    onPreviewChanged: {
        // (read from the preview itself: previewSlides may not be worked out yet while the pane is being built)
        if (root.previewSlideIndex >= (root.preview.slides || []).length)
            root.previewSlideIndex = 0
    }
    readonly property var mainRows: {
        const marks = root.hasUserData ? (root.chapterMarks || ({}).valueOf()) : ({}).valueOf()
        const rows = []
        for (const verse of root.chapterVerses) {
            const mark = marks[String(verse.number)]
            const marked = !!(mark && mark.highlight === true)
            const hasNote = !!((mark && mark.note) || "")
            const split = verse.split
            if (!split || split.length === 0) {
                rows.push({ number: verse.number, text: verse.text, continuation: false, isSplit: false,
                            partIndex: 0, marked: marked, hasNote: hasNote })
                continue
            }
            for (const piece of split) {
                const cont = piece.continuation === true
                rows.push({ number: verse.number, text: piece.text,
                            partIndex: Number(piece.partIndex ?? 0),
                            continuation: cont, isSplit: true,
                            marked: cont ? false : marked, hasNote: cont ? false : hasNote })
            }
        }
        return rows
    }
    readonly property string templateId: { root.engineRevision; return root.adapter.templateId() }
    readonly property string templateName: { root.engineRevision; return root.adapter.templateName(root.templateId) }
    readonly property bool usingDefaultTemplate: root.templateId === root.adapter.defaultTemplateId()

    // ---- which template the OUTPUT really renders --------------------------------------------
    property int styleRevision: 0
    Connections {
        target: OutputListModel
        // Fires when the active output's style changes, when a style is saved, and
        // when a template the style wears is edited. The tab BUILDS its slides with the style's template when it
        // names one (SlideBuilder::templateId), so the preview and the list are re-read with it too.
        function onActiveStyleChanged() {
            root.styleRevision++
            root.engineRevision++
            root.refillIfStale()
        }
    }
    readonly property string outputStyleTemplateId: {
        root.styleRevision
        return (root.adapter && root.adapter.contentType)
            ? OutputListModel.activeStyleTemplateId(root.adapter.contentType) : ""
    }
    // The tab's own pick (templateId) wins over the style's; "from style" only when it is the style's that is showing.
    readonly property bool templateFromOutputStyle: root.outputStyleTemplateId !== ""
        && root.templateId === root.outputStyleTemplateId
    // The template the pencil edits and the row names: the one the centre preview is drawn with.
    readonly property string effectiveTemplateId: root.templateFromOutputStyle ? root.outputStyleTemplateId : root.templateId
    readonly property string effectiveTemplateName: root.templateFromOutputStyle
        ? root.adapter.templateName(root.outputStyleTemplateId)
        : root.templateName
    readonly property string templateRowText: root.effectiveTemplateId === ""
        ? qsTr("Default — no template")
        : ((root.effectiveTemplateName !== "" ? root.effectiveTemplateName : qsTr("Missing template"))
           + (root.templateFromOutputStyle ? qsTr(" (from style)") : ""))
    readonly property var options: SettingsService.values

    // ---- WHERE THE READER WAS (user call: "make the app remember its state and
    readonly property string readingKey: (root.adapter && root.adapter.readingKey)
        ? String(root.adapter.readingKey) : ""
    // The place read back from the store, held until the open it belongs to has
    // applied it (then it is cleared, so a later open never jumps backwards).
    property var readingRestore: null
    property var readingPlace: null
    property string readingStamp: ""
    // What the NEXT open puts back: the picked numbers, and the row that was on
    // screen (paragraph + piece — see topRowIdentity).
    property var restorePicked: []
    property bool refillResendLive: false   // a re-cut started while this tab's paragraph was on air (Slide mode)
    property var restoreRow: null
    property bool rememberedSplit: false
    property bool hasRememberedSplit: false
    // The fill options the rows ON SCREEN were cut with, captured when their chapter
    // was opened; and the one stale state a re-read was already tried for.
    property string openFillSignature: ""
    property string rowsFillSignature: ""
    property string refillTriedFor: ""
    readonly property string fillSignature: {
        const p = root.adapter ? String(root.adapter.optionsPrefix || "") : ""
        const v = root.options || ({})
        return [root.templateId, p, v[p + ".verseNumbers"],
                v[p + ".splitLongVerses"], v[p + ".wordsPerSlide"]].join("|")
    }
    // What the walk picked last time it was read back. `selected` is re-set on every
    // walk step, usually to the same place, and the line was written each time; the walk's
    // own moves are what `ScrollFollow walk` reports.
    property string loggedSelection: ""
    onSelectedChanged: {
        if (root.scrollSourced && LiveOutputService.scrollMode) {
            const now = JSON.stringify(root.selected)
            if (now !== root.loggedSelection) {
                root.loggedSelection = now
                EngineBridge.log("info", "ScrollFollow", "selection is now " + now
                                 + " (walk paragraph " + (root.followedScrollPiece || "none") + ")")
            }
        }
        root.touchReading()
        root.notePartsRead()
        // A restored pick (the reading place read back at startup) raises a page that was left up.
        root.syncCenterPreview()
    }
    onChapterNumberChanged: root.touchReading()
    onBookIndexChanged: root.touchReading()
    Timer {
        id: saveReadingTimer
        interval: 350
        onTriggered: root.saveReading()
    }

    // ---- "RELOADING", NOT "EMPTY" (user call: give the library panes a quiet
    property bool libraryReloading: false
    function noteSources() {
        if (root.sources.length > 0) {
            root.libraryReloading = false
            reloadGrace.stop()
            return
        }
        if (!root.libraryReloading) {
            root.libraryReloading = true
            reloadGrace.restart()
        }
    }
    readonly property bool showReloading: root.sources.length === 0
        && (root.libraryReloading || !EngineBridge.booted || root.book !== null
            || (root.adapter && root.adapter.loading && root.adapter.loading()))
    function libraryHint() {
        if (root.sources.length > 0)
            return ""
        if (root.showReloading) {
            if (root.book !== null)
                return qsTr("Reloading the library…")
            return (root.adapter && root.adapter.loadingText)
                ? String(root.adapter.loadingText) : qsTr("Reloading the library…")
        }
        return (root.adapter && root.adapter.emptyText)
            ? String(root.adapter.emptyText) : qsTr("Nothing here yet.")
    }
    onSourcesChanged: root.noteSources()
    Timer {
        id: reloadGrace
        interval: 4000
        // The grace is only for a list that was never seen non-empty; an open passage
        // keeps the loading wording for as long as the library takes.
        onTriggered: if (!root.book) root.libraryReloading = false
    }

    Connections {
        target: root.adapter ? root.adapter : null
        function onChanged() {
            root.engineRevision++
            root.syncSources()
            // A template edit, a reload or an option written behind the pane leaves
            // the list holding a cut the tab no longer asks for (see refillIfStale).
            root.refillIfStale()
        }
        function onSearchCached(text) {
            if (root.searching && searchInput.text.trim() === text)
                root.runSearch(text)
        }
    }
    Component.onCompleted: {
        root.restoreHistoryAuto()   // Auto comes back on as it was left (when settings are already in)
        root.noteSources()
        root.loadReading()
        root.syncSources()
        root.syncCenterPreview()
        SettingsService.whenReady(function () {
            root.loadReading()
            root.syncSources()
            root.syncCenterPreview()
        })
    }

    // ---- the reader's place (see readingKey) -------------------------------------

    function readingState() {
        if (!root.book || root.sourceId === "")
            return null
        const picked = root.selected.slice()
        const at = picked.length > 0
            ? { number: Number(picked[0]), partIndex: 0 }
            : root.topRowIdentity()
        return {
            source: String(root.sourceId),
            book: String(root.book.id),
            chapter: Number(root.chapterNumber),
            picked: picked,
            row: at
        }
    }
    // The session's own copy. Cheap enough to take on every move (a scroll's idle, a
    // pick, a chapter change) and independent of the engine, which is the point.
    function captureReading() {
        if (root.readingKey === "")
            return
        const state = root.readingState()
        if (!state)
            return
        const stamp = JSON.stringify(state)
        if (stamp === root.readingStamp)
            return
        root.readingStamp = stamp
        root.readingPlace = state
    }
    function saveReading() {
        root.captureReading()
        if (root.readingKey === "" || !SettingsService.ready || root.readingPlace === null)
            return
        const text = JSON.stringify(root.readingPlace)
        if (String(SettingsService.values[root.readingKey] ?? "") !== text)
            SettingsService.setValue(root.readingKey, text)
    }
    function touchReading() {
        if (root.readingKey === "")
            return
        root.captureReading()
        saveReadingTimer.restart()
    }
    // Read once per pane, and again when the engine's store lands: a pre-boot read
    // sees nothing, and acting on that is what sticks the wrong place.
    function loadReading() {
        if (root.readingKey === "" || root.readingRestore !== null)
            return
        if (root.book !== null)
            return
        if (root.readingPlace !== null) {
            root.readingRestore = root.readingPlace
            EngineBridge.log("info", "OpenTrace", "reading place from MEMORY (this session): "
                             + root.readingPlace.book + " " + root.readingPlace.chapter)
            return
        }
        const raw = String(SettingsService.values[root.readingKey] ?? "")
        if (raw === "")
            return
        try {
            const state = JSON.parse(raw)
            if (state && typeof state === "object" && state.book !== undefined) {
                root.readingRestore = state
                EngineBridge.log("info", "OpenTrace", "reading place from SETTINGS: "
                                 + state.book + " " + state.chapter)
            }
        } catch (e) {
            // A value this build cannot read is simply no remembered place.
        }
    }

    // ---- opening things ----

    // Keeps a valid Bible open: the one used last, else the first installed.
    function syncSources() {
        if (!SettingsService.ready && root.readingPlace === null)
            return
        root.loadReading()
        const list = root.sources
        if (list.length === 0) {
            if (!root.book && root.chapterVerses.length === 0) {
                root.sourceId = ""
                root.books = []
            }
            return
        }
        if (root.currentSource) {
            if (root.books.length === 0)
                root.openSource(root.sourceId)
            return
        }
        const lastKey = (root.adapter && root.adapter.sessionSourceKey) ? String(root.adapter.sessionSourceKey) : ""
        if (lastKey !== "") {
            const last = String(SettingsService.values[lastKey] ?? "")
            const known = list.find((b) => b.id === last)
            if (known) {
                root.openSource(known.id)
                return
            }
        }
        root.openSource(list[0].id)
    }

    function openSource(id) {
        if (id === root.sourceId && root.books.length > 0)
            return
        const previousBook = root.book ? root.book.id : ""
        root.sourceId = id
        root.books = root.adapter.books(id)
        if (root.readingRestore !== null) {
            if (root.books.length === 0)
                return
            const state = root.readingRestore
            const saved = String(state.source ?? "") === String(id)
                ? root.books.findIndex((b) => String(b.id) === String(state.book)) : -1
            root.readingRestore = null
            if (saved >= 0) {
                root.restorePicked = Array.isArray(state.picked) ? state.picked.slice() : []
                root.restoreRow = state.row || null
                root.openBook(saved, Number(state.chapter) || 0)
                return
            }
        }
        const same = root.books.findIndex((b) => b.id === previousBook)
        root.openBook(same >= 0 ? same : 0, same >= 0 ? root.chapterNumber : 0)
        const lastKey = (root.adapter && root.adapter.sessionSourceKey) ? String(root.adapter.sessionSourceKey) : ""
        // Only once the store is up: a write before it loads is refused, and the
        // remember-last-source value is not what an in-memory restore depends on.
        if (lastKey !== "" && SettingsService.ready
                && String(SettingsService.values[lastKey] ?? "") !== id)
            SettingsService.setValue(lastKey, id)
    }

    function openBook(index, chapter) {
        const __b0 = Date.now()
        root.bookIndex = Math.max(0, Math.min(index, root.books.length - 1))
        const b = root.book
        if (!b)
            return
        revealBook(root.bookIndex)
        const wanted = chapter > 0 && b.chapters.indexOf(chapter) >= 0 ? chapter : b.chapters[0]
        const __b1 = Date.now()
        root.openChapter(wanted, true)
        EngineBridge.log("info", "OpenTrace",
                         "openBook reveal=" + (__b1 - __b0) + "ms chapter=" + (Date.now() - __b1) + "ms")
    }

    function revealBook(index) {
        const y = 4 + index * 28
        if (y < booksFlick.contentY)
            booksFlick.contentY = Math.max(0, y - 4)
        else if (y + 28 > booksFlick.contentY + booksFlick.height)
            booksFlick.contentY = Math.max(0, Math.min(y + 28 - booksFlick.height + 4, booksFlick.contentHeight - booksFlick.height))
    }
    function revealChapter(chapter) {
        const idx = root.book ? root.book.chapters.indexOf(chapter) : -1
        if (idx < 0)
            return
        const y = 4 + idx * 28
        if (y < chaptersFlick.contentY)
            chaptersFlick.contentY = Math.max(0, y - 4)
        else if (y + 28 > chaptersFlick.contentY + chaptersFlick.height)
            chaptersFlick.contentY = Math.max(0, Math.min(y + 28 - chaptersFlick.height + 4, chaptersFlick.contentHeight - chaptersFlick.height))
    }

    function openChapter(number, selectFirst) {
        const __c0 = Date.now()
        root.peekIndex = -1                   // (a real open ends any hover peek)
        root.peekVerses = []
        root.previewSlideIndex = 0
        root.chapterNumber = number
        root.searching = false
        root.chapterSelectFirst = selectFirst
        root.chapterSelectLast = false
        // The options this read is cut with, held so the list can tell later whether
        // the rows it shows still match what the tab says (see refillIfStale).
        root.openFillSignature = root.fillSignature
        root.chapterVerses = []
        revealChapter(number)
        root.selected = []
        root.chapterToken++
        const token = root.chapterToken
        const bookId = root.book ? root.book.id : ""
        root.chapterStartedAt = Date.now()
        if (root.pendingGoTo && (root.pendingGoTo.bookId !== bookId || root.pendingGoTo.chapter !== number))
            root.pendingGoTo = null
        if (!bookId) {
            root.chapterVerses = []
            root.chapterLoading = false
            return
        }
        root.chapterLoading = true
        versesFlick.positionViewAtBeginning()   // (the top is originY, not 0 — see listEndY)
        root.followedRowIndex = -1
        if (root.adapter && root.adapter.chapterAsync) {
            root.adapter.chapterAsync(root.sourceId, bookId, number, token)
        } else {
            root.applyChapter(token, root.sourceId, bookId, number,
                              root.adapter ? root.adapter.chapter(root.sourceId, bookId, number) : [])
        }
    }

    function applyChapter(token, sourceId, bookId, number, rows) {
        if (token !== root.chapterToken || sourceId !== root.sourceId
                || !root.book || bookId !== root.book.id || number !== root.chapterNumber)
            return
        const startedAt = root.chapterStartedAt
        const opened = root.chapterLoading
        const anchor = opened ? null : root.topRowIdentity()
        root.chapterVerses = rows
        root.chapterLoading = false
        if (anchor)
            root.restoreRowAnchor(anchor)
        const pending = root.pendingGoTo
        if (opened && pending && pending.bookId === bookId && pending.chapter === number) {
            const end = pending.verseEnd > 0 ? pending.verseEnd : pending.verseStart
            const picked = rows.map((v) => v.number).filter((n) => n >= pending.verseStart && n <= end)
            root.pendingGoTo = null
            if (picked.length > 0) {
                root.selected = picked
                root.anchorVerse = picked[0]
                root.previewSlideIndex = 0
                root.revealVerse(picked[0])
                if (root.adapter && root.adapter.contentType === "table" && pending.matchText)
                    root.selectMatchingSubpart(picked[0], pending.matchText)
            }
        } else if (opened && (root.restorePicked.length > 0 || root.restoreRow !== null)) {
            const numbers = rows.map((v) => v.number)
            const picked = root.restorePicked.filter((n) => numbers.indexOf(Number(n)) >= 0)
            root.restorePicked = []
            if (picked.length > 0) {
                root.selected = picked
                root.anchorVerse = picked[0]
                root.previewSlideIndex = 0
            }
            const at = root.restoreRow
            root.restoreRow = null
            root.revealRemembered(at, picked)
            if (root.refillResendLive) {
                root.refillResendLive = false
                if (picked.length > 0) {
                    const first = Number(picked[0])
                    Qt.callLater(() => root.stageOutputPart(first, 0))   // (once the preview holds the new parts)
                }
            }
        } else if (opened && root.chapterSelectLast && rows.length > 0) {
            const v = rows[rows.length - 1]
            root.selected = [v.number]
            root.anchorVerse = v.number
            root.centerRow(v.number, v.partIndex ?? 0, true)
        } else if (opened && root.chapterSelectFirst && rows.length > 0) {
            root.selected = [rows[0].number]
            root.anchorVerse = rows[0].number
            root.centerRow(rows[0].number, 0, true)
        }
        if (opened) {
            root.rowsFillSignature = root.openFillSignature
            root.touchReading()
            EngineBridge.log("info", "OpenTrace", "openChapter n=" + number
                             + " async=" + (Date.now() - startedAt) + "ms rows=" + rows.length)
        }
    }

    Connections {
        target: TheTableService
        function onPreviewChapterReady(token, bookId, chapter, rows) {
            if (root.adapter && root.adapter.contentType === "table")
                root.applyPeekChapter(token, bookId, chapter, rows)
        }
        function onChapterReady(token, bookId, number, rows) {
            if (root.adapter && root.adapter.contentType === "table")
                root.applyChapter(token, root.sourceId, bookId, number, rows)
        }
    }
    Connections {
        target: ScriptureService
        function onChapterReady(token, bibleId, bookId, number, rows) {
            if (root.adapter && root.adapter.contentType !== "table")
                root.applyChapter(token, bibleId, bookId, number, rows)
        }
    }

    // A verse was clicked: alone, with Ctrl added or removed, with Shift as a range from the last one.
    function selectVerse(number, ctrl, shift) {
        root.previewSlideIndex = 0
        let next
        if (shift && root.anchorVerse > 0) {
            const lo = Math.min(root.anchorVerse, number), hi = Math.max(root.anchorVerse, number)
            next = root.chapterVerses.map((v) => v.number).filter((n) => n >= lo && n <= hi)
        } else if (ctrl) {
            next = root.selected.indexOf(number) >= 0 ? root.selected.filter((n) => n !== number) : root.selected.concat([number])
            root.anchorVerse = number
        } else {
            next = [number]
            root.anchorVerse = number
        }
        root.selected = next.sort((a, b) => a - b)
    }

    function selectSubpart(number, partIndex) {
        root.selected = [number]
        root.anchorVerse = number
        root.previewSlideIndex = 0
        const slides = root.adapter.preview(root.sourceId, root.book.id, root.chapterNumber, [number]).slides || []
        for (let i = 0; i < slides.length; ++i) {
            const parts = slides[i].parts || []
            if (parts.some((part) => part.number === number && part.partIndex === partIndex)) {
                root.previewSlideIndex = i
                return
            }
        }
    }

    function stageSubpart(number, partIndex) {
        root.selectSubpart(number, partIndex)
        root.stageOutputPart(number, partIndex)
    }

    // A SINGLE CLICK ON A ROW TAKES IT (no double-click per verse or paragraph: faster under pressure).
    // Live, it moves the OUTPUT, so it only fires while this pane's own pick is what the output shows;
    // not live, it only STAGES the pick, so any click may do it. Ctrl/Shift clicks stay selection-only,
    // and the setting turns the whole thing off.
    readonly property string rowPickRef: root.lineStepOwnerRef !== "" ? root.lineStepOwnerRef : root.referenceText
    readonly property bool singleClickLive: SettingsService.values["preferences.singleClickLive"] !== false
        && root.book !== null && root.book !== undefined
        // NOT LIVE: a click only STAGES this pane's pick — it lands in the monitor preview and takes
        // nothing from anyone, so it needs no ownership gate. The gate below is about LIVE content:
        // an accidental click in another pane must not take over what is already on air.
        && (!LiveOutputService.live
            || (!!root.adapter
                && ((!!root.adapter.liveIsOurs && root.adapter.liveIsOurs(root.rowPickRef))
                    || (!!root.adapter.stagedIsOurs && root.adapter.stagedIsOurs(root.rowPickRef)))))
    property string lastRowPick: ""
    property double lastRowPickAt: 0
    // The one way a row goes on air (a double-click, or a single click while live). A double-click is two clicks, so
    // the same row twice inside the double-click time is one pick, not two.
    function pickRow(number, partIndex, isSplit) {
        const key = number + "|" + partIndex
        const now = Date.now()
        if (key === root.lastRowPick && now - root.lastRowPickAt < 450)
            return
        root.lastRowPick = key
        if (isSplit) {
            root.stageSubpart(number, partIndex)
        } else {
            root.selectVerse(number, false, false)
            root.stageOutputPart(number, partIndex)
        }
        // Stamped when the pick is DONE: a pick can take longer than the double-click time (measured: 470 ms on a
        // real passage), and the second click of the double-click is only delivered afterwards.
        root.lastRowPickAt = Date.now()
    }

    property bool followSelectorMoves: true
    // THE PIECE THE OPERATOR JUST PICKED (see followLiveStep): a click and the ‹ ›
    // set it before staging, so the follow can tell an operator's page from a step's.
    property var operatorPiece: null
    property string followedStepSignature: ""
    function followLiveStep() {
        if (!root.book)
            return
        root.refreshLiveFlowSlide()
        if (!root.followSelectorMoves)
            return
        const raw = LiveOutputService.live ? LiveOutputService.onAirSlideRaw : LiveOutputService.stagedSlideRaw
        const parts = (raw && raw.parts) || []
        if (parts.length === 0)
            return
        const op = root.operatorPiece
        const opMatches = (part) => op && Number(part.number) === Number(op.number)
                                         && Number(part.partIndex ?? 0) === Number(op.part)
        if (op && parts.some(opMatches)) {
            root.operatorPiece = null
            root.selected = [Number(op.number)]
            root.anchorVerse = Number(op.number)
            const mine = root.previewSlides
            for (let i = 0; i < mine.length; ++i) {
                if ((mine[i].parts || []).some(opMatches)) {
                    root.previewSlideIndex = i
                    break
                }
            }
            root.followedStepSignature = root.lineStepOwnerRef
                + (LiveOutputService.live ? "|live|" : "|staged|")
                + Number(op.number) + "|" + Number(op.part)
            root.centerRow(Number(op.number), Number(op.part))
            EngineBridge.log("info", "FollowLiveStep",
                "keptOperatorPick number=" + Number(op.number)
                + " partIndex=" + Number(op.part)
                + " previewIndex=" + root.previewSlideIndex
                + " (the pane's own pick, not the paragraph's head)")
            return
        }
        if (root.scrollSourced && LiveOutputService.scrollMode) {
            EngineBridge.log("info", "ScrollFollow",
                "staged slide names paragraph " + parts[0].number + " part=" + (parts[0].partIndex ?? 0)
                + " — ignored while scrolling; walk is on " + (root.followedScrollPiece || "none")
                + " selected=" + JSON.stringify(root.selected))
            return
        }
        const number = parts[0].number
        const partIndex = parts[0].partIndex ?? 0
        const signature = root.lineStepOwnerRef + (LiveOutputService.live ? "|live|" : "|staged|")
            + number + "|" + partIndex
        if (signature === root.followedStepSignature)
            return          // the same step, announced again: already followed
        root.followedStepSignature = signature
        const selectionChanging = root.selected.length !== 1 || root.selected[0] !== number
        EngineBridge.log("info", "FollowLiveStep",
            "number=" + number + " partIndex=" + partIndex
            + " selectionChanging=" + selectionChanging
            + " prevSelected=" + JSON.stringify(root.selected)
            + " live=" + LiveOutputService.live
            + " liveFlowSlideNull=" + (root.liveFlowSlide === null)
            + " lineStepOwnerRef=" + root.lineStepOwnerRef
            + " referenceTextBefore=" + root.referenceText)
        if (selectionChanging) {
            root.selected = [number]
            root.anchorVerse = number
        }
        const slides = root.adapter.preview(root.sourceId, root.book.id, root.chapterNumber, [number]).slides || []
        for (let i = 0; i < slides.length; ++i) {
            const p = slides[i].parts || []
            if (p.some((part) => part.number === number && (part.partIndex ?? 0) === partIndex)) {
                root.previewSlideIndex = i
                root.centerRow(number, partIndex)
                EngineBridge.log("info", "FollowLiveStep",
                    "done previewSlideIndex=" + i
                    + " referenceTextAfter=" + root.referenceText
                    + " liveFlowSlideNullAfter=" + (root.liveFlowSlide === null))
                return
            }
        }
    }
    Connections {
        target: LiveOutputService
        function onStagedChanged() {
            if (root.lineStepOwnerRef !== "" && !LiveOutputService.live
                    && LiveOutputService.stagedIsOurs(root.lineStepOwnerRef))
                root.followLiveStep()
        }
        function onOnAirChanged() {
            if (root.lineStepOwnerRef !== "" && LiveOutputService.live
                    && LiveOutputService.onAirTitle === root.lineStepOwnerRef)
                root.followLiveStep()
        }
    }

    function selectMatchingSubpart(number, query) {
        if (!root.book || !root.adapter || root.adapter.contentType !== "table")
            return
        const words = SearchWords.words(query)
        if (words.length === 0)
            return
        // `words` contains only alphanumerics, so it is safe to insert directly
        // into the regex. Reuse the pane's already-built preview slides.
        const ordered = new RegExp("\\b" + words.join("\\b\\W+(?:\\w+\\W+){0,2}") + "\\b", "i")
        const slides = root.previewSlides
        let best = null
        for (let slideIndex = 0; slideIndex < slides.length; ++slideIndex) {
            for (const part of slides[slideIndex].parts || []) {
                if (Number(part.number) !== number)
                    continue
                const text = String(part.text || "")
                const lower = text.toLowerCase()
                let count = 0
                for (const word of words)
                    if (SearchWords.test(new RegExp("\\b" + word + "\\b", "i"), text))
                        ++count
                const phrase = SearchWords.test(ordered, lower)
                if (!best || (phrase && !best.phrase) || (phrase === best.phrase && count > best.count))
                    best = { slideIndex: slideIndex, partIndex: Number(part.partIndex), count: count, phrase: phrase }
            }
        }
        if (!best || best.count === 0)
            return
        root.selected = [number]
        root.anchorVerse = number
        root.previewSlideIndex = best.slideIndex
        const rowIndex = root.mainRows.findIndex((row) => Number(row.number) === number
                                                     && Number(row.partIndex ?? 0) === best.partIndex)
        root.revealRow(rowIndex)
    }

    // The slide of the pick's preview that shows a paragraph's PIECE (the pair a
    // continuation row carries), or -1 when the pick has no such slide.
    function slideIndexForPart(number, partIndex) {
        const slides = root.previewSlides
        for (let i = 0; i < slides.length; ++i) {
            const parts = slides[i].parts || []
            if (parts.some((p) => Number(p.number) === Number(number)
                                   && Number(p.partIndex ?? 0) === Number(partIndex)))
                return i
        }
        return -1
    }

    function chapterOutputSlides() {
        const output = []
        for (const verse of root.chapterVerses) {
            const slides = root.adapter.slides(root.sourceId, root.book.id, root.chapterNumber, [verse.number])
            for (const slide of slides)
                output.push(slide)
        }
        return output
    }

    function currentRowIndex(direction) {
        const parts = root.previewSlideParts
        if (parts.length > 0) {
            const at = root.rowIndexForPart(parts[0].number, parts[0].partIndex ?? 0)
            if (at >= 0)
                return at
        }
        if (root.selected.length === 0)
            return -1
        return root.rowIndexFor(direction > 0 ? root.selected[root.selected.length - 1]
                                              : root.selected[0])
    }

    // Put the pick on one ROW, and the preview on that row's own piece.
    function focusRow(row) {
        root.selected = [row.number]
        root.anchorVerse = row.number
        root.previewSlideIndex = 0
        // An operator's own pick always moves the list (force) — the stand-down
        // rule exists for the automatic follow, not for a click.
        root.centerRow(row.number, row.partIndex ?? 0, true)
        Qt.callLater(function () {
            const i = root.slideIndexForPart(row.number, row.partIndex ?? 0)
            if (i >= 0)
                root.previewSlideIndex = i
        })
    }

    function step(direction) {
        if (!root.book || root.mainRows.length === 0)
            return false
        // A chapter still being read has no rows to walk yet: a press now would find no
        // current row and (below) read as "past the edge".
        if (root.chapterLoading)
            return false
        const at = root.currentRowIndex(direction)
        const to = at + direction
        if (at >= 0 && to >= 0 && to < root.mainRows.length) {
            root.focusRow(root.mainRows[to])
            return true
        }
        if (at < 0) {
            if (root.chapterVerses.length > 0) {
                root.focusRow(root.mainRows[direction > 0 ? 0 : root.mainRows.length - 1])
                return true
            }
            return false
        }
        // A REAL edge: the pick is the first (or last) row of what is being read. The
        // step STOPS here: it does not throw the reader into the neighbouring chapter,
        // sermon or book (that is what the chapter and book lists are for).
        return false
    }

    function stepChapter(direction, withinBook) {
        if (!root.book)
            return false
        const chapters = root.book.chapters || []
        const ci = chapters.indexOf(root.chapterNumber) + direction
        if (ci >= 0 && ci < chapters.length) {
            root.openChapter(chapters[ci], direction > 0)
            root.chapterSelectLast = direction < 0
            return true
        }
        if (withinBook === true)
            return false
        const bi = root.bookIndex + direction
        if (bi >= 0 && bi < root.books.length) {
            const b = root.books[bi]
            const chs = b && b.chapters ? b.chapters : []
            if (chs.length === 0) {
                root.openBook(bi, 0)
                return true
            }
            // openBook opens the chapter it is given (and announces "select first"),
            // so the step's own half is just which END of the new book to land on.
            root.openBook(bi, direction > 0 ? chs[0] : chs[chs.length - 1])
            root.chapterSelectFirst = direction > 0
            root.chapterSelectLast = direction < 0
            return true
        }
        return false
    }

    // Jumps to a passage the engine resolved from typed text: { bookId, chapter, verseStart, verseEnd }.
    function goTo(ref) {
        root.peekIndex = -1
        root.peekVerses = []
        const index = root.books.findIndex((b) => b.id === ref.bookId)
        if (index < 0)
            return
        const targetBook = root.books[index]
        const chapters = targetBook ? targetBook.chapters : []
        const target = ref.chapter > 0 && chapters.indexOf(ref.chapter) >= 0
                     ? ref.chapter : (chapters.length > 0 ? chapters[0] : 0)
        const locationChanged = root.bookIndex !== index || root.chapterNumber !== target
        if (locationChanged || root.chapterLoading) {
            root.pendingGoTo = ref.verseStart > 0
                ? { bookId: ref.bookId, chapter: target, verseStart: ref.verseStart, verseEnd: ref.verseEnd,
                    matchText: ref.matchText || "" }
                : null
            if (locationChanged)
                root.openBook(index, target)
            return
        }
        if (ref.verseStart > 0) {
            const to = ref.verseEnd > 0 ? ref.verseEnd : ref.verseStart
            const picked = root.chapterVerses.map((v) => v.number).filter((n) => n >= ref.verseStart && n <= to)
            if (picked.length > 0) {
                root.selected = picked
                root.anchorVerse = picked[0]
                root.previewSlideIndex = 0
                root.revealVerse(picked[0])
                if (root.adapter && root.adapter.contentType === "table" && ref.matchText)
                    root.selectMatchingSubpart(picked[0], ref.matchText)
            }
        }
    }

    onFilterChanged: {
        if (root.filter.trim() === "")
            root.clearCitationMatches()   // (the box never calls the provider with "")
        const ref = root.adapter.resolve(root.filter, root.sourceId)
        if (ref.bookId !== undefined)
            root.goTo(ref)
    }

    property int corpusRevision: 0
    function corpusCacheLanded() {
        root.corpusRevision++
        if (root.peekIndex >= 0)
            root.peekSuggestion(root.peekIndex)
        if (root.pendingJump !== "" && root.adapter) {
            const typed = root.pendingJump
            const jumpRef = root.adapter.resolve(typed, root.sourceId)
            if (jumpRef.bookId !== undefined) {
                root.pendingJump = ""
                root.goTo(jumpRef)
            }
        }
        if (root.filter.trim() !== "") {
            const ref = root.adapter ? root.adapter.resolve(root.filter, root.sourceId) : ({
                bookId: undefined
            })
            if (ref.bookId !== undefined)
                root.goTo(ref)
        }
    }

    readonly property var visibleBooks: {
        root.corpusRevision   // a reference resolution just landed: re-ask
        const needle = root.filter.trim().toLowerCase()
        if (needle === "")
            return root.books
        // A complete reference resolves — jump done, whole list stays (the popup does the moving).
        if (root.adapter.resolve(root.filter, root.sourceId).bookId !== undefined)
            return root.books
        const named = root.books.filter((b) => b.name.toLowerCase().indexOf(needle) >= 0)
        return named.length > 0 ? named : root.books
    }

    readonly property string activeQuery: root.searching ? searchInput.text : root.filter

    readonly property var highlightRegex: {
        const words = root.highlightQuery.trim().toLowerCase().split(/\s+/).filter((w) => w.length >= 2)
        if (words.length === 0)
            return null   // nothing to highlight (an empty or one-letter query)
        const safeWords = words.map((w) => SearchWords.pattern(w))
        const boundary = root.exact ? "\\b" : ""
        return new RegExp(boundary + "(" + safeWords.join("|") + ")" + boundary, "gi")
    }

    function highlight(text) {
        const source = String(text ?? "")
        if (source === "")
            return ""
        const re = root.highlightRegex
        if (!re)
            return source
        const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
        // Qt StyledText ignores background-color on spans (bold survived, the yellow
        // didn't render — user screenshot). A colored <font> is honored.
        const gold = String(Theme.highlightInk)
        return esc(source).replace(re, '<b><font color="' + gold + '">$1</font></b>')
    }
    // Words light up inside the verses ONLY for the pane's own words search (its pill). The tab
    // box above is a search across the BOOKS (or sermons): what is typed there finds a book, it
    // never runs against the words of the text, so it must not paint them either — "jo" lit up
    // every "jo" in a chapter, and the seeded passage line lit up every "the" and "is".
    readonly property bool canHighlight: root.searching && root.activeQuery.trim().length >= 2

    function citeRow(book, index, cite, paragraph) {
        let code = "", title = cite
        let m = /^(\d{2}\s*-\s*\d{4}[A-Za-z]?)\s*-\s*(.+)$/.exec(cite)
        if (!m)
            m = /^(\d{2}\s*-\s*\d{4}[A-Za-z]?)\s+(\S.*)$/.exec(cite)
        if (m) {
            code = m[1].replace(/\s+/g, "")
            title = m[2].trim()
        }
        const para = Number(paragraph) > 0 ? Number(paragraph) : 0
        return { label: para > 0 ? title + " \u00b7 \u00b6" + para : title,
                 trailing: code,
                 cite: cite,
                 para: para,
                 ref: { bookId: book.id, chapter: book.chapters[index], verseStart: para, verseEnd: para } }
    }

    function paragraphPick(text) {
        const needle = String(text == undefined ? "" : text).trim().toLowerCase()
        const toks = needle.split(/\s+/)
        if (toks.length < 2 || !/^\d{1,4}$/.test(toks[toks.length - 1]))
            return null
        const code = toks.slice(0, -1).join("").replace(/\s+/g, "")
        if (code === "" || !/^[0-9][0-9a-z\-]*$/.test(code))
            return null
        const digits = code.replace(/[^0-9]/g, "").length
        if (code.indexOf("-") < 0 && digits < 3)
            return null
        return { code: code, para: parseInt(toks[toks.length - 1], 10) }
    }

    function citationRest(text, cite) {
        const needle = TheTableService.citationNeedle(text)
        let i = 0
        let j = 0
        while (j < cite.length && i < needle.length) {
            const c = cite[j]
            // The run of spaces beside a dash is the part the two forms differ on.
            if (c === " " && (cite[j + 1] === "-" || (j > 0 && cite[j - 1] === "-"))) {
                ++j
                continue
            }
            if (c.toLowerCase() !== needle[i])
                return ""
            ++i
            ++j
        }
        return i === needle.length ? cite.slice(j) : ""
    }

    // ---- THE TABLE'S TITLE SEARCH CORRECTS A MISSPELT WORD ---------------------------------------------------------
    // The words of every sermon title, counted once per library listing.
    property var titleWordCache: null
    function titleWords() {
        if (root.titleWordCache !== null && root.titleWordCache.books === root.books)
            return root.titleWordCache.words
        const words = {}
        for (const b of root.books) {
            for (const cite of (b.chapterTitles || [])) {
                for (const w of (String(cite).toLowerCase().match(/[a-z]+/g) || []))
                    words[w] = (words[w] || 0) + 1
            }
        }
        root.titleWordCache = { books: root.books, words: words }
        return words
    }
    // Edits between two short words (a swapped neighbouring pair counts as one).
    function typoDistance(a, b) {
        const d = []
        for (let i = 0; i <= a.length; ++i) {
            d.push([i])
            for (let j = 1; j <= b.length; ++j) {
                if (i === 0) {
                    d[0].push(j)
                    continue
                }
                let v = Math.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1))
                if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1])
                    v = Math.min(v, d[i - 2][j - 2] + 1)
                d[i].push(v)
            }
        }
        return d[a.length][b.length]
    }
    // The last word of `text` (still being typed, so a word's BEGINNING) put right: the nearest beginning of a title word
    // that gives at least one title — fewest edits first; then a replaced or swapped letter over a missing or extra one;
    // then the longer start in common with what was typed; then the most titles. Four letters or more (shorter ones are
    // anyone's guess), letters only. Null when nothing near enough exists.
    function correctTitleWord(text) {
        const m = /([A-Za-z]{4,})$/.exec(text)
        if (!m)
            return null
        const typed = m[1].toLowerCase()
        const head = text.slice(0, text.length - m[1].length)
        const allowed = typed.length <= 6 ? 1 : 2
        const candidates = {}
        for (const word in root.titleWords()) {
            if (word[0] !== typed[0])
                continue
            for (const length of [typed.length, typed.length - 1, typed.length + 1]) {
                const start = word.slice(0, length)
                if (start.length < 3 || start === typed || candidates[start] !== undefined)
                    continue
                const edits = root.typoDistance(typed, start)
                if (edits > allowed)
                    continue
                let common = 0
                while (common < start.length && start[common] === typed[common])
                    ++common
                candidates[start] = { start: start, edits: edits, shape: start.length === typed.length ? 0 : 1, common: common }
            }
        }
        const ranked = Object.keys(candidates).map((k) => candidates[k])
            .sort((a, b) => (a.edits - b.edits) || (a.shape - b.shape) || (b.common - a.common))
        let best = null
        for (const c of ranked) {
            if (best !== null && (c.edits !== best.edits || c.shape !== best.shape || c.common !== best.common))
                break
            const fixedText = head + c.start
            const needle = fixedText.trim().toLowerCase()
            const matches = []
            for (const b of root.books) {
                const titles = b.chapterTitles || []
                for (let i = 0; i < b.chapters.length; i++) {
                    const cite = String(titles[i] || "")
                    if (cite !== "" && cite.toLowerCase().indexOf(needle) >= 0)
                        matches.push({ book: b, index: i, cite: cite })
                }
            }
            if (matches.length > 0 && (best === null || matches.length > best.matches.length))
                best = { text: fixedText, matches: matches, edits: c.edits, shape: c.shape, common: c.common }
        }
        return best
    }

    function suggest(text, sourceId) {
        const rows = []
        let completion = null
        // True when the typed chapter can no longer grow a digit (no chapter 120..129 exists
        // for "12"): the box may put the divider in at once instead of after its pause.
        let dividerNow = false
        if (!root.adapter || !text)
            return { rows: rows, complete: completion }
        const needle = String(text).trim().toLowerCase()
        if (needle === "")
            return { rows: rows, complete: completion }
        if (root.books.length > 0 && root.books[0].chapterTitles !== undefined) {
            if (/^\d{2}$/.test(needle)) {
                const yearName = "19" + needle
                const yearBook = root.books.find((b) => String(b.name).toLowerCase() === yearName)
                if (yearBook) {
                    const yearMatches = []
                    const titles = yearBook.chapterTitles || []
                    for (let i = 0; i < yearBook.chapters.length; i++) {
                        const cite = String(titles[i] || "")
                        if (cite.toLowerCase().indexOf(needle + "-") === 0)
                            yearMatches.push(root.citeRow(yearBook, i, cite))
                    }
                    return { rows: yearMatches, complete: "-" }
                }
            }
            const paraPick = root.paragraphPick(needle)
            if (paraPick) {
                for (const b of root.books) {
                    const titles = b.chapterTitles || []
                    for (let i = 0; i < b.chapters.length; i++) {
                        const cite = String(titles[i] || "")
                        if (cite === "")
                            continue
                        const row = root.citeRow(b, i, cite)
                        if (row.trailing.toLowerCase() !== paraPick.code)
                            continue
                        const have = b.verseCounts && b.verseCounts.length === b.chapters.length
                                     ? Number(b.verseCounts[i]) : 0
                        const para = (have === 0 || paraPick.para <= have) ? paraPick.para : 0
                        return { rows: [root.citeRow(b, i, cite, para)], complete: "" }
                    }
                }
            }
            if (needle.length >= 2) {
                const citeNeedle = TheTableService.citationNeedle(text)
                const matches = []
                for (const b of root.books) {
                    const titles = b.chapterTitles || []
                    for (let i = 0; i < b.chapters.length; i++) {
                        const cite = String(titles[i] || "")
                        if (cite === "")
                            continue
                        if (cite.toLowerCase().indexOf(needle) >= 0
                                || TheTableService.citationNeedle(cite).indexOf(citeNeedle) >= 0)
                            matches.push({ book: b, index: i, cite: cite })
                    }
                }
                // Unique at 5+ chars: complete inline, no list (the resolve jumps).
                // Unique below 5: one-row list — click it, the fill must not fire.
                if (matches.length === 1 && needle.length >= 5 && !root.bibleBookNamed(needle)) {
                    return { rows: [], complete: root.citationRest(text, matches[0].cite) }
                }
                if (matches.length > 0)
                    return { rows: matches.map((m) => root.citeRow(m.book, m.index, m.cite)), complete: "" }
                // NO TITLE HAS WHAT WAS TYPED: correct the word being typed to the nearest one the titles do have
                // ("reva" -> "reve"), the box taking the correction as its text.
                const fixed = root.bibleBookStarting(needle) ? null : root.correctTitleWord(String(text))
                if (fixed)
                    return { rows: fixed.matches.map((m) => root.citeRow(m.book, m.index, m.cite)), complete: "",
                             replace: fixed.text, freeze: false }   // (not frozen: the next letter goes on the word)
            }
            return { rows: [], complete: "" }
        }
        // AUTO-CORRECT: what is typed, ignoring spaces, case and punctuation ("1joh", "1 JOH"),
        // is the start of exactly ONE book's name -> the box takes the book's own spelling plus
        // chapter 1 verse 1 ("1 John 1:1"), that "1:1" selected so the next number typed replaces
        // it. Several books = no guess (a guess would swallow the next letter: "Judges" could not be typed).
        const squash = (v) => String(v).toLowerCase().replace(/[^a-z0-9]/g, "")
        const squashed = squash(needle)
        if (squashed !== "" && !/^d+$/.test(squashed)) {
            const named = root.books.filter((b) => squash(b.name).indexOf(squashed) === 0)
            if (named.length === 1) {
                // The book is settled, so the box shows the whole reference it means — "1 John 1:1", the
                // configured divider included (it used to stop at "1 John 1", which hid the verse separator
                // and read as unfinished). "1:1" (or its divider form) is selected: the next digit replaces
                // it, so the operator edits the chapter/verse themself.
                const divider = root.referenceDivider()
                return { rows: [], complete: "", replace: named[0].name + " 1" + divider + "1",
                         replaceSelect: 2 + divider.length }
            }
        }
        const starts = root.books.filter((b) => b.name.toLowerCase().indexOf(needle) === 0 ||
                                                needle.indexOf(b.name.toLowerCase()) === 0)
        if (starts.length === 1) {
            const bk = starts[0], bkLower = bk.name.toLowerCase()
            if (bkLower.indexOf(needle) === 0)
                completion = bk.name.slice(needle.length) + " "
            else {
                // A book typed in full plus a chapter number: the box offers the configured divider
                // and a space, so the next digits type the verse straight through (the
                // auto-divider — the user asked why the colon no longer appeared here).
                const rest = needle.slice(bkLower.length).trim()
                if (/^\d+$/.test(rest) && bk.chapters.indexOf(parseInt(rest, 10)) >= 0) {
                    completion = root.referenceDivider() + " "
                    dividerNow = !bk.chapters.some((c) => String(c).length > rest.length &&
                                                        String(c).indexOf(rest) === 0)
                }
            }
        }
        if (starts.length === 1 && starts[0].chapterTitles && starts[0].chapterTitles.length > 0 &&
                needle === starts[0].name.toLowerCase()) {
            const yr = starts[0]
            for (let i = 0; i < yr.chapters.length; i++) {
                const cite = String(yr.chapterTitles[i] || "")
                if (cite !== "")
                    rows.push(root.citeRow(yr, i, cite))
            }
            // No 8-row cap here (books keep theirs): a year holds a hundred+ sermons and
            // the popup list is a Flickable — it scrolls under its own maxHeight cap.
            return { rows: rows, complete: completion, dividerNow: dividerNow }
        }
        // Nothing to LIST: the tab box has no dropdown. Only the inline completion is offered.
        return { rows: [], complete: completion, dividerNow: dividerNow }
    }

    property var resolvedWords: []
    property int searchToken: 0
    property int resolveToken: 0
    property int hitCursor: -1
    function stepHit(delta) {
        const rows = root.searchResults
        if (rows.length === 0)
            return false
        const next = root.hitCursor < 0
                   ? (delta < 0 ? rows.length - 1 : 0)
                   : Math.max(0, Math.min(rows.length - 1, root.hitCursor + delta))
        root.hitCursor = next
        if (hitsList && hitsList.visible)
            hitsList.positionViewAtIndex(next, ListView.Contain)
        return true
    }
    // LEAVING THE PANE'S SEARCH (the × at the top right of its results, or Esc): the
    // THE WORDS LAST SEARCHED are remembered per tab, also across a restart: saved as they are typed and when the search
    // is left (however it is left), read back when it is first opened.
    readonly property string wordSearchKey: !root.adapter ? ""
        : root.adapter.contentType === "table" ? "session.tableWordSearch"
        : root.adapter.contentType === "scripture" ? "session.scriptureWordSearch" : ""
    function rememberWords() {
        if (root.wordSearchKey !== "")
            SettingsService.setValue(root.wordSearchKey, searchInput.text)
    }
    onSearchingChanged: if (!root.searching) {
        root.rememberWords()
        root.logSearch()
    }
    // INTO SEARCH HISTORY: a search the reader stayed with (paused on its results, left it, entered it, or took a
    // result from it), never each keystroke.
    function logSearch(paused) {
        if (root.wordSearchKey !== "" && root.userApi && searchInput.text.trim().length >= 2)
            root.userApi.noteSearch(searchInput.text, paused === true)
    }
    onSearchResultsChanged: if (root.searching && root.searchResults.length > 0) searchSettle.restart()
    Timer {
        id: searchSettle
        interval: 1500
        onTriggered: if (root.searching && root.searchResults.length > 0) root.logSearch(true)
    }
    function openWordSearch(words) {
        root.searching = true
        root.searchResults = []
        searchInput.text = words
        searchInput.forceActiveFocus()
        searchInput.selectAll()
        pillDebounce.stop()
        root.rememberWords()
        root.runSearch(words)
    }

    // chapter's paragraph list comes back as it was. The words stay in the box: opening the search again brings them
    // back (and their results), selected, so typing replaces them.
    function cancelSearch() {
        root.searching = false
        pillDebounce.stop()
        root.runSearch("")
    }

    function runSearch(text) {
        root.hitCursor = -1
        const t = text.trim()
        if (t === "") {
            root.resolvedWords = []
            root.searchResults = []
            root.resolveToken++
            root.searchToken++
            return
        }
        const tableSearch = root.adapter && root.adapter.contentType === "table"
        if (tableSearch) {
            root.resolveToken++
            root.resolvedWords = []
        } else {
            root.resolveToken++
            SearchService.resolveWordsAsync(text, root.resolveToken)
        }
        // The chapter lock rides along as the scope (empty = the whole tab, as
        // it always was); adapters without the feature ignore the extra pair.
        if (root.adapter && root.adapter.searchAsync) {
            root.searchToken++
            root.adapter.searchAsync(text, root.sourceId, root.searchToken, root.exact,
                                     root.lockedBookId, root.lockedChapter)
        } else {
            root.searchResults = root.adapter.search(text, root.sourceId, root.exact,
                                                     root.lockedBookId, root.lockedChapter)
        }
    }
    function toggleScopeLock() {
        if (!root.book) return   // nothing open to lock to
        root.scopeLock = !root.scopeLock
    }
    function rescopeSearch() {
        if (!root.searching || searchInput.text.trim() === "")
            return
        root.runSearch(searchInput.text)
    }
    onLockedBookIdChanged: root.rescopeSearch()
    onLockedChapterChanged: root.rescopeSearch()
    // The padlock's click: flip the mode and re-run what is already typed, so the
    // list changes under the user's eyes instead of waiting for the next keystroke.
    function toggleExact() {
        root.exact = !root.exact
        if (root.searching && searchInput.text.trim() !== "")
            root.runSearch(searchInput.text)
    }
    // The worker's answer — stale tokens dropped (a fast typist's older
    // keystrokes resolve into the void, same as the search's).
    function applyResolvedWords(token, rows) {
        if (token !== root.resolveToken) return
        root.resolvedWords = rows
    }
    function applySearchResults(token, rows) {
        if (token !== root.searchToken) return   // a stale keystroke's answer
        root.searchResults = rows
        if (root.adapter && root.adapter.contentType === "table") {
            root.resolveToken++
            if (searchInput.text.trim() === "")
                root.resolvedWords = []
            else
                SearchService.resolveWordsAsync(searchInput.text, root.resolveToken)
        }
    }
    // Word-resolution worker answers (applyResolvedWords above).
    Connections {
        target: SearchService
        function onWordsResolved(token, rows) { root.applyResolvedWords(token, rows) }
    }

    readonly property string highlightQuery: {
        const typed = SearchWords.words(root.activeQuery)
        if (root.exact || !root.searching)
            return typed.join(" ")
        // (No Array.flat in the QML JS engine — plain loops keep it portable.)
        for (const w of root.resolvedWords) {
            const parts = String(w.resolved).toLowerCase().match(/[a-z0-9]+/g) || []
            for (const p of parts)
                if (typed.indexOf(p) < 0) typed.push(p)
        }
        return typed.join(" ")
    }

    TextMetrics {
        id: probeMetrics
        font.family: Theme.fontFamily
        font.pixelSize: 15
    }
    function collapseSnippet(text) {
        return String(text ?? "").replace(/\s*\n+\s*/g, " ").replace(/\s+/g, " ").trim()
    }
    // Keep The Table's result title to three words after its citation code so
    // the highlighted paragraph excerpt stays readable beside it.
    function compactTableResultTitle(row) {
        const citation = String((row && row.citation) || (row && row.reference) || "")
        const match = /^(\d{2}\s*-\s*\d{4}[A-Za-z]?)\s*-\s*(.*)$/.exec(citation)
        if (!match)
            return citation
        const words = match[2].trim().split(/\s+/).filter((word) => word !== "")
        const title = words.length > 3 ? words.slice(0, 3).join(" ") + "…" : words.join(" ")
        return match[1].replace(/\s+/g, "") + " - " + title
    }
    function centeredSnippet(snippet, availableWidth, measuredAdvance) {
        const text = root.collapseSnippet(snippet)
        if (text === "" || availableWidth <= 0)
            return text
        // How much text fits the row: measure the whole snippet once and scale.
        let advance = Number(measuredAdvance)
        if (!(advance > 0)) {
            probeMetrics.text = text
            advance = probeMetrics.advanceWidth
        }
        const perChar = advance / Math.max(1, text.length)
        const fit = perChar > 0 ? Math.max(24, Math.floor(availableWidth / perChar)) : 90
        const span = Math.ceil(fit * 1.25)
        const words = root.highlightQuery.split(/\s+/).filter((w) => w.length >= 2)
        const low = SearchWords.plain(text).toLowerCase()   // (only places the window: a few characters' drift is fine)
        let hit = -1
        let bestCovered = 0
        for (const w of words) {
            let at = low.indexOf(w)
            let tried = 0
            while (at >= 0 && tried < 24) {   // a 220-char snippet cannot hold many
                let covered = 0
                const until = at + span
                for (const other of words) {
                    const o = low.indexOf(other, at)
                    if (o >= 0 && o < until) ++covered
                }
                if (covered > bestCovered || (covered === bestCovered && hit < 0)) {
                    bestCovered = covered
                    hit = at
                }
                at = low.indexOf(w, at + 1)
                ++tried
            }
        }
        if (hit < 0)
            return text
        let start = Math.max(0, Math.round(hit - fit * 0.35))
        // Never begin mid-word: step back to the space before the window.
        if (start > 0) {
            const before = text.lastIndexOf(" ", start)
            start = before > 0 ? before + 1 : 0
        }
        const window = text.substring(start, start + span)
        return start > 0 ? "… " + window : window
    }

    // ---- tab-search autocomplete ------------------------------------------------
    function paneSuggestions(text) {
        const res = root.suggest(text, root.sourceId)
        if (root.books.length > 0 && root.books[0].chapterTitles !== undefined) {
            root.allMatches = res.rows || []
            root.citationMatches = root.allMatches
            root.lastSuggestRows = root.allMatches
            root.matchCursor = -1
            root.bookCursor = -1
            root.chapterCursor = -1
            if (root.citationMatches.length > 0)
                root.column = 2
            return { rows: [], complete: res.complete || "", replace: res.replace || "", freeze: res.freeze }
        }
        root.lastSuggestRows = []
        return { rows: [], complete: res.complete || "", replace: res.replace || "",
                 replaceSelect: res.replaceSelect || 0, dividerNow: res.dividerNow === true }
    }
    // The Scripture reference divider (Settings · Scripture), with ":" as the default and the
    // fallback for a blank value: every reference this pane writes uses this one character.
    function referenceDivider() {
        const d = String(SettingsService.values["scripture.referenceDivider"] ?? ":")
        return d === "" ? ":" : d
    }
    // Enter on a reference that names a chapter but no verse ("1 John 1"): the verse it means is
    // the first, so the box is filled in as "1 John 1:1" (and the pane lands on it).
    function completeReference(text) {
        if (!root.adapter || root.isTablePane)
            return ""
        const typed = String(text).trim()
        if (typed === "")
            return ""
        const ref = root.adapter.resolve(typed, root.sourceId)
        if (ref.bookId === undefined || !(Number(ref.chapter) > 0) || Number(ref.verseStart) > 0)
            return ""
        const book = root.books.find((b) => b.id === ref.bookId)
        return book ? String(book.name) + " " + Number(ref.chapter) + root.referenceDivider() + "1" : ""
    }
    readonly property bool isTablePane: root.books.length > 0 && root.books[0].chapterTitles !== undefined
    function paneSearchSeed() {
        if (!root.book || !root.adapter)
            return ""
        const chapter = root.chapterNumber
        if (!(chapter > 0))
            return ""
        if (!root.isTablePane) {
            // Scripture (the only other tab that registers a suggestion provider and
            // opens one passage at a time): book + chapter, verse still to be typed.
            const name = String(root.book.name || "")
            return name === "" ? "" : name + " " + chapter + root.referenceDivider() + " "
        }
        const text = String(root.adapter.reference(root.book.name, chapter, []) || "")
        if (text === "")
            return ""
        // The citation line is the sermon's whole name; the trailing space opens the
        // paragraph slot, so digits typed next name a paragraph ("…Commission 56").
        return text + " "
    }

    function jumpToTyped(text) {
        if (!root.adapter)
            return
        const typed = String(text)
        if (typed.trim() === "") {
            root.pendingJump = ""
            return
        }
        const ref = root.adapter.resolve(typed, root.sourceId)
        if (ref && ref.bookId !== undefined) {
            root.pendingJump = ""
            root.goTo(ref)
            return
        }
        root.pendingJump = typed
    }
    // The typed text still waiting on a reference read ("" = nothing pending).
    property string pendingJump: ""
    // A walked result was OPENED (Enter, or a double-click on its row): the search is
    // finished, and the host clears its query so the tab is back to plain browsing.
    signal matchTaken()

    // ---- THE OTHER READING TAB'S ANSWER TO WHAT IS TYPED -----------------------------------------------------------
    // Set by the tab bar (CrossTabSearch): a Bible reference typed in The Table, a sermon typed in Scripture. A line of
    // its own — above the list when strong (the typing can only mean the other tab; Enter takes it), below it when it
    // is only a name both tabs know ("mark", "revelation"): then the list keeps Enter until the line is clicked or
    // walked to.
    property var crossHit: null          // { tab, badge, label, strong, valid, ref, boxText, query } or null
    property bool crossFocused: false    // walked to with Down (the line below the list)
    readonly property bool crossActive: root.crossHit !== null
        && (root.crossFocused || (root.crossHit.strong === true && root.matchCursor < 0))
    readonly property int crossRowHeight: 36
    readonly property int crossTopInset: root.crossHit !== null && root.crossHit.strong === true ? root.crossRowHeight : 0
    readonly property int crossBottomInset: root.crossHit !== null && root.crossHit.strong !== true ? root.crossRowHeight : 0
    onCrossHitChanged: root.crossFocused = false
    signal crossChosen()
    // Up / Down while that line is up. True = the key is spent here.
    function stepCross(direction) {
        if (root.crossHit === null)
            return false
        const count = root.citationMatches.length
        if (root.crossHit.strong === true) {
            if (direction < 0 && root.matchCursor <= 0) {
                root.matchCursor = -1
                return true
            }
            return count === 0
        }
        if (root.crossFocused) {
            if (direction < 0) {
                root.crossFocused = false
                if (count > 0) {
                    root.matchCursor = count - 1
                    root.peekSuggestion(count - 1)
                }
            }
            return true
        }
        if (direction > 0 && (count === 0 || root.matchCursor === count - 1)) {
            root.matchCursor = -1
            root.crossFocused = true
            return true
        }
        return count === 0
    }

    // The Bible's books, handed to The Table by the tab bar: a book's name typed in its search is not a slip of the keys
    // to be corrected into a title word, nor to be finished into the one sermon that has it.
    property var bibleBooks: []
    function squashName(v) { return String(v).toLowerCase().replace(/[^a-z0-9]/g, "") }
    function bibleBookNamed(text) {
        const s = root.squashName(text)
        return s !== "" && root.bibleBooks.some((b) => root.squashName(b.name) === s || root.squashName(b.name) === s + "s")
    }
    function bibleBookStarting(text) {
        const s = root.squashName(text)
        return s !== "" && root.bibleBooks.some((b) => root.squashName(b.name).indexOf(s) === 0)
    }

    // A picked row jumps to its passage: book only = open the book; chapter = open that
    // chapter (vessels through goTo, so selection/scroll behave exactly like a resolve).
    function applySuggestion(ref) {
        if (ref && ref.bookId !== undefined) {
            root.goTo(ref)
            // A search pick IS an open, so it lands in the tab's record (History). The
            // app-wide search goes through the same function (see the screen's
            // openSermonAt / openVerseAt), so one line covers both.
            if (Number(ref.chapter) > 0)
                root.noteSermonUsed(ref.bookId, ref.chapter)
        }
    }

    // ---- search matches (The Table, IN THE PANE) + hover peek --------------------
    property var citationMatches: []    // [{ label, trailing, cite, ref }] (citeRow shape)
    property var lastSuggestRows: []    // (the popup's rows — Scripture only now)
    property int peekIndex: -1
    property int peekRequestToken: 0
    property int matchCursor: -1
    function stepMatch(delta) {
        const rows = root.citationMatches
        if (rows.length === 0)
            return false
        const next = root.matchCursor < 0
                   ? (delta < 0 ? rows.length - 1 : 0)
                   : Math.max(0, Math.min(rows.length - 1, root.matchCursor + delta))
        if (next === root.matchCursor)
            return true            // at an end: the key is still ours, the caret stays put
        root.matchCursor = next
        root.peekRow = 0           // a new result opens on its first paragraph
        root.hoveredMatch = -2     // the arrows own the preview (a stray hover-exit must not clear it)
        peekClear.stop()
        root.peekSuggestion(next)
        if (matchesList && matchesList.visible)
            matchesList.positionViewAtIndex(next, ListView.Contain)
        return true
    }
    // ---- ESC: the search is abandoned, not just emptied --------------------------
    property var searchReturn: null
    function beginSearch() {
        if (root.searchReturn !== null || !root.book)
            return
        root.bookCursor = -1
        root.chapterCursor = -1
        root.searchReturn = { bookId: root.book.id, chapter: root.chapterNumber,
                              picked: root.selected.slice(),
                              slide: root.previewSlideIndex,
                              row: root.topRowIdentity() }
    }
    function endSearch() {
        const back = root.searchReturn
        root.searchReturn = null
        root.allMatches = []
        root.clearCitationMatches()
        root.matchCursor = -1
        root.bookCursor = -1
        root.chapterCursor = -1
        root.pendingJump = ""
        root.column = 2
        if (!back || !root.book || root.books.length === 0)
            return false
        if (root.book.id === back.bookId && root.chapterNumber === back.chapter) {
            root.selected = back.picked.slice()
            root.previewSlideIndex = back.slide
            if (back.row)
                root.revealRemembered(back.row, back.picked)
            return true
        }
        const index = root.books.findIndex((b) => b.id === back.bookId)
        if (index < 0)
            return false
        root.restorePicked = back.picked.slice()
        root.restoreRow = back.row
        root.openBook(index, back.chapter)
        return true
    }

    function takeMatch() {
        const row = root.matchCursor >= 0 ? root.citationMatches[root.matchCursor] : null
        if (!row || !row.ref)
            return ""
        root.contentPicked()
        const cite = String(row.cite !== undefined ? row.cite : row.label)
        let target = row.ref
        if (root.column === 3 && root.peekRow >= 0 && root.peekRow < root.peekVerses.length) {
            const paragraph = Number(root.peekVerses[root.peekRow].number)
            if (paragraph > 0)
                target = Object.assign({}, row.ref, {
                    verseStart: paragraph,
                    verseEnd: paragraph,
                    matchText: root.searching ? searchInput.text : ""
                })
        }
        root.applySuggestion(target)
        root.allMatches = []
        root.clearCitationMatches()
        root.bookCursor = -1
        root.chapterCursor = -1
        root.column = 2
        root.searching = false
        // TAKEN IS TAKEN: the search is committed, so there is nothing left for Esc to
        // take the reader back from.
        root.searchReturn = null
        root.matchTaken()
        return cite
    }
    property var peekVerses: []          // [{ number, text }] while hovering a match
    property int peekRow: 0
    function peekSuggestion(index) {
        if (index < 0 || !root.adapter) {
            root.peekRequestToken++
            root.peekIndex = -1
            root.matchCursor = -1
            root.peekVerses = []
            root.peekRow = 0
            return
        }
        const row = root.citationMatches[index]
        const ref = row ? row.ref : null
        const ch = ref ? ref.chapter : 0
        if (!(ch > 0)) {
            root.peekRequestToken++
            root.peekIndex = -1
            root.peekVerses = []
            return
        }
        root.peekRequestToken++
        const token = root.peekRequestToken
        root.peekIndex = index
        root.peekRow = 0
        if (root.adapter.chapterPeekAsync) {
            root.peekVerses = []
            root.adapter.chapterPeekAsync(root.sourceId, ref.bookId, ch, token)
        } else {
            root.peekVerses = root.adapter.chapter(root.sourceId, ref.bookId, ch)
        }
    }
    function applyPeekChapter(token, bookId, chapter, rows) {
        if (token !== root.peekRequestToken || root.peekIndex < 0)
            return
        const current = root.citationMatches[root.peekIndex]
        if (!current || !current.ref || current.ref.bookId !== bookId || current.ref.chapter !== chapter)
            return
        root.peekVerses = rows
    }
    function clearCitationMatches() {
        root.peekRequestToken++
        root.citationMatches = []
        root.lastSuggestRows = []
        root.peekIndex = -1
        root.matchCursor = -1
        root.peekVerses = []
        root.peekRow = 0
        root.hoveredMatch = -1
    }
    property int hoveredMatch: -1
    // The deferred clear behind the row-to-row hover hand-off (see matchHover).
    // Non-zero so it runs AFTER both halves of a move have been delivered.
    Timer {
        id: peekClear
        interval: 16
        onTriggered: if (root.hoveredMatch === -1) root.peekSuggestion(-1)
    }

    // What a dragged verse carries into a project: the passage (the selected verses when this one is among them, else just this one).
    function dragPayload(numbers) {
        if (!root.book)
            return null
        const nums = numbers.slice().sort((a, b) => a - b)
        const ref = root.adapter.reference(root.book.name, root.chapterNumber, nums)
        return { kind: "reference", items: [{ ref: ref, name: ref, meta: { source: root.sourceId, book: root.book.id, chapter: root.chapterNumber, verses: nums } }] }
    }

    function syncReadingWordBudget() {
        if (!root.adapter || !root.adapter.optionsPrefix)
            return
        const v = Number(SettingsService.value(root.adapter.optionsPrefix + ".wordsPerSlide"))
        // A WRITE accessor is a property assignment in QML — calling it threw
        // "Property 'setReadingWordBudget' … is not a function" on every stage.
        LiveOutputService.readingWordBudget = (v > 0 ? v : 40)
    }

    function buildSlides() {
        if (root.selected.length === 0 || !root.book)
            return []
        return root.adapter.slides(root.sourceId, root.book.id, root.chapterNumber, root.selected)
    }

    function chapterItemText(verse) {
        const numbersOn = root.options[root.adapter.optionsPrefix + ".verseNumbers"] === true
        const body = String(verse.text ?? "")
        if (!numbersOn)
            return body
        return String(verse.number ?? "") + " " + body
    }

    function chapterPassage() {
        const numbersOn = root.options[root.adapter.optionsPrefix + ".verseNumbers"] === true
        const cached = root.chapterPassageIndex
        if (cached && cached.verses === root.chapterVerses && cached.numbersOn === numbersOn)
            return cached

        const rowsByNumber = new Map()
        for (const row of root.mainRows) {
            const key = String(row.number)
            if (!rowsByNumber.has(key))
                rowsByNumber.set(key, [])
            rowsByNumber.get(key).push(row)
        }

        let text = ""
        const items = []
        for (const verse of root.chapterVerses) {
            const continuation = Number(verse.partIndex ?? 0) > 0
                || String(verse.number ?? "").indexOf("-") >= 0
            if (continuation)
                continue
            if (items.length > 0)
                text += "\n"
            const itemText = root.chapterItemText(verse)
            const start = text.length
            const rowStarts = []
            for (const row of rowsByNumber.get(String(verse.number)) || []) {
                const found = itemText.indexOf(String(row.text ?? ""))
                if (found >= 0)
                    rowStarts.push({ start: found, partIndex: Number(row.partIndex ?? 0) })
            }
            rowStarts.sort((a, b) => a.start - b.start)
            items.push({
                number: Number(verse.number),
                partIndex: Number(verse.partIndex ?? 0),
                start: start,
                end: start + itemText.length,
                text: itemText,
                rowStarts: rowStarts
            })
            text += itemText
        }
        const index = { verses: root.chapterVerses, numbersOn: numbersOn, text: text, items: items }
        root.chapterPassageIndex = index
        return index
    }

    function readingPagesFromChapter(number, partIndex) {
        // (No pre-check on the list here: the passage is built first and the pick is
        // matched against the items it actually contains, below.)
        const row = root.mainRows.find((r) => Number(r.number) === Number(number)
                                              && Number(r.partIndex ?? 0) === Number(partIndex ?? 0))
        const passage = root.chapterPassage()
        const text = passage.text
        const items = passage.items
        const picked = items.find((it) => it.number === Number(number)
                                          && it.partIndex === Number(partIndex ?? 0))
                       || items.find((it) => it.number === Number(number))
        if (!picked)
            return { pages: [], index: 0 }
        let selectedOffset = picked.start
        if (row) {
            const found = text.indexOf(String(row.text ?? ""), picked.start)
            if (found >= 0 && found < picked.end)
                selectedOffset = found
        }

        const setting = Number(root.options[root.adapter.optionsPrefix + ".wordsPerSlide"] ?? 40)
        const wordsPerScreen = Math.max(3, Math.floor(setting))
        const word = /\S+/g
        const matches = []
        let match
        while ((match = word.exec(text)) !== null)
            matches.push({ start: match.index, end: word.lastIndex })
        const pages = []
        const selectedWord = matches.findIndex((entry) => entry.start >= selectedOffset)
        const pivot = selectedWord < 0 ? matches.length : selectedWord
        const appendRange = (from, to) => {
            if (from >= to)
                return
            const start = from === 0 ? 0 : matches[from].start
            const end = to < matches.length ? matches[to].start : text.length
            // A page that ends where a paragraph ends would carry that break as a
            // trailing blank line when drawn on its own; a space is the same one character and draws nothing.
            // `paragraphEnd` remembers that it WAS a break: the pages are joined back into one passage
            // (LiveOutputService::activatePendingTextSource), and there the break must be a break again — as a space
            // the next paragraph's number ran on at the end of the line ("irregular. 4 Well, ...") instead of
            // starting its own line at the left.
            const body = text.slice(start, end)
            pages.push({ body: body.replace(/\n$/, " "), start: start, paragraphEnd: body.endsWith("\n") })
        }
        const before = []
        for (let back = pivot; back > 0; ) {
            const from = Math.max(0, back - wordsPerScreen)
            before.unshift({ from: from, to: back })
            back = from
        }
        for (const range of before)
            appendRange(range.from, range.to)
        let selectedPage = pages.length
        let cursor = pivot
        while (cursor < matches.length) {
            const next = Math.min(cursor + wordsPerScreen, matches.length)
            appendRange(cursor, next)
            cursor = next
        }
        if (pages.length > 0)
            selectedPage = Math.min(selectedPage, pages.length - 1)
        if (typeof EngineBridge !== "undefined")
            EngineBridge.log("info", "ChapterPassage",
                "number=" + number + " part=" + partIndex
                + " itemStart=" + picked.start + " selectedOffset=" + selectedOffset
                + " pivot=" + pivot
                + " pages=" + pages.length + " startPage=" + Math.max(0, selectedPage)
                + " pageAt=" + (pages.length > 0
                                ? String(pages[Math.max(0, selectedPage)].body).slice(0, 30) : "-")
                + " head=" + text.slice(0, 30))
        return { pages: pages, index: Math.max(0, selectedPage) }
    }

    function pieceAtChapterOffset(charOffset) {
        const items = root.chapterPassage().items
        if (items.length === 0)
            return null

        let low = 0
        let high = items.length
        while (low < high) {
            const middle = Math.floor((low + high) / 2)
            if (items[middle].end < charOffset)
                low = middle + 1
            else
                high = middle
        }
        const item = items[Math.min(low, items.length - 1)]
        let rowLow = 0
        let rowHigh = item.rowStarts.length
        const localOffset = charOffset - item.start
        while (rowLow < rowHigh) {
            const middle = Math.floor((rowLow + rowHigh) / 2)
            if (item.rowStarts[middle].start <= localOffset)
                rowLow = middle + 1
            else
                rowHigh = middle
        }
        const partIndex = rowLow > 0
            ? item.rowStarts[rowLow - 1].partIndex
            : item.partIndex
        // The chapter offsets this piece covers, so a caller can answer "still the same piece?" without searching again.
        const from = item.start + (rowLow > 0 ? item.rowStarts[rowLow - 1].start : 0)
        const to = item.start + (rowLow < item.rowStarts.length ? item.rowStarts[rowLow].start : item.end - item.start)
        return { number: item.number, partIndex: partIndex, from: from, to: Math.max(to, from + 1) }
    }

    function playPicked() {
        if (!root.book || root.selected.length === 0)
            return
        root.contentPicked()
        root.adoptOwnScrollMode()
        // (A sermon that goes on air is used — recorded when it LANDS on air, in notePartsRead, for this button
        // and for every other way of going live alike; noting it here as well counted the ▶ button twice.)
        LiveOutputService.noteOperatorJump()
        const kind = root.adapter.contentType
        if (kind !== "" && !OutputListModel.activeStyleAllows(kind)) {
            EventBus.notify(qsTr("%1 is switched off in this output's style.").arg(root.adapter.tabLabel),
                            "warning", qsTr("On air"), "live.style.gate")
            return
        }
        // ONE PICK ROUTE. Enter / Play picks the piece the pane is showing (else the selection's first) and hands it to
        // stageOutputPart — the same function a click and a double-click use — so the slide set, the passage's start and
        // the reference the outputs are told are built in one place. (This used to send the whole chapter's set with its
        // own start piece, and the outputs then sat differently from a click's pick.)
        const previewed = root.previewSlides[root.previewSlideIndex]
        const shownParts = (previewed && previewed.parts) || []
        const inPick = shownParts.length > 0
            && shownParts.every((p) => root.selected.indexOf(Number(p.number)) >= 0)
        const slides = root.buildSlides()
        if (slides.length === 0)
            return
        const first = inPick ? shownParts[0] : ((slides[0] && slides[0].parts) || [])[0]
        if (first && root.stageOutputPart(Number(first.number), Number(first.partIndex ?? 0)))
            return
        // Nothing here can be read as a passage piece (content without parts): the plain go-live of the whole selection.
        root.lineStepOwnerRef = root.referenceText
        root.goLiveRequested(root.referenceText, slides)
        root.scrollPiece = null
        if (LiveOutputService.scrollMode)
            root.ensureScrollSource()
        root.refreshLiveFlowSlide()
    }

    // A PICK GOES OUT IN THIS TAB'S OWN MODE. Each reading tab keeps its Slide/Scroll choice ("<tab>.scrollWalk");
    // a show's slide taken in between switches the wall to Slide (shows are Slide-only) without touching that
    // choice — and the next pick here went out in Slide although the tab was left in Scroll. So the tab's own
    // choice is put back right before it sends a pick (not saved: it IS the saved choice).
    function adoptOwnScrollMode() {
        const p = root.adapter ? String(root.adapter.optionsPrefix || "") : ""
        const stored = p !== "" ? String(SettingsService.values[p + ".scrollWalk"] ?? "") : ""
        if (stored === "scroll" || stored === "slide") {
            const want = stored === "scroll"
            if (LiveOutputService.scrollMode !== want) {
                EngineBridge.log("info", "ReadScrollMode", "pick in " + p + ": its own mode back (" + stored + ")")
                LiveOutputService.scrollMode = want
            }
        }
    }
    // SLIDE / SCROLL FROM THE TAB ITSELF (the centre page's mode tag): the wall's own
    // toggle, saved as THIS tab's choice — the same key the wall adopts when the tab is shown.
    function toggleScrollMode() {
        const p = root.adapter ? String(root.adapter.optionsPrefix || "") : ""
        const enabled = !LiveOutputService.scrollMode
        LiveOutputService.scrollMode = enabled
        if (p !== "")
            SettingsService.setValue(p + ".scrollWalk", enabled ? "scroll" : "slide")
        EventBus.notify(enabled
            ? qsTr("Scroll mode on — the arrows move through the reading text.")
            : qsTr("Slide mode on — the arrows change slides."),
            "info", qsTr("Monitor"), "ui.monitor.mode")
    }
    // This tab's Scroll walk is the one on air (or staged): a ‹ › press there is a line of it.
    function scrollWalkIsOurs() {
        const owned = LiveOutputService.live
            ? LiveOutputService.onAirTitle === root.lineStepOwnerRef
            : LiveOutputService.stagedIsOurs(root.lineStepOwnerRef)
        return LiveOutputService.scrollMode && !!root.scrollPiece && owned
    }
    // THE CENTRE PAGE'S WHEEL IN SLIDE MODE: it only BROWSES — the preview's next slide, else the next paragraph or verse —
    // and stages or sends nothing: the reader may just be looking for something. (In Scroll mode the page scrolls the
    // passage itself: see the frame's browsePassage. It never moves the walk, the tiles or the outputs.)
    function browseStep(direction) {
        if (!root.stepSlide(direction, false))
            root.step(direction)
    }
    function stepAndPlay(direction) {
        // SCROLL MODE: the arrows walk this pane's passage line by line. A boundary
        // press stays in scroll mode instead of turning into a slide or passage jump.
        if (root.scrollWalkIsOurs()) {
            LiveOutputService.lineStep(direction)
            return
        }
        // THE ‹ › DELIBERATELY STAGE (per the pane's design): a jump, so each output
        // fits the page it lands on instead of reusing the previous page's size.
        LiveOutputService.noteOperatorJump()
        if (root.matchCursor >= 0 && root.matchCursor < root.citationMatches.length) {
            const row = root.citationMatches[root.matchCursor]
            if (row && row.ref) {
                root.applySuggestion(row.ref)
                root.clearCitationMatches()
            }
        }
        if (root.stepSlide(direction, true))
            return
        const before = root.referenceText
        const moved = root.step(direction)
        if (!moved && root.referenceText === before)
            return          // nothing that way (the first/last passage of them all)
        if (!moved) {
            if (root.previewSlides.length > 0)
                root.previewSlideIndex = direction < 0 ? root.previewSlides.length - 1 : 0
        }
        Qt.callLater(function () { root.playSlideAt(root.previewSlideIndex) })
    }

    function stepSlide(direction, publish) {
        const slides = root.previewSlides
        if (slides.length < 2)
            return false                          // nothing to walk: one slide
        const next = root.previewSlideIndex + direction
        if (next < 0 || next >= slides.length)
            return false                          // at this end of the pick
        root.previewSlideIndex = next             // the pane's preview follows at once
        const piece = (slides[next].parts || [])[0]
        if (piece) {
            root.operatorPiece = { number: Number(piece.number), part: Number(piece.partIndex ?? 0) }
            root.centerRow(piece.number, piece.partIndex ?? 0, true)
        }
        if (publish)
            root.playSlideAt(next)
        return true
    }

    function outputSlideAt(index) {
        const slides = root.previewSlides
        if (index < 0 || index >= slides.length)
            return null
        const parts = slides[index].parts || []
        if (parts.length === 0)
            return null
        const number = parts[0].number
        const partIndex = parts[0].partIndex ?? 0
        const output = root.chapterOutputSlides()
        for (let i = 0; i < output.length; ++i) {
            const slide = output[i]
            if ((slide.parts || []).some((part) => part.number === number
                                                   && (part.partIndex ?? 0) === partIndex))
                return { slide: slide, output: output, index: i }
        }
        return null
    }

    property var scrollPiece: null
    property var scrollOutput: null
    property int scrollIndex: 0
    property bool scrollSourced: false
    property var scrollPages: []
    // The chapter passage a Scroll pick reads from, or null where there is none. The
    // single place it is built, for the pick itself and for a later switch to Scroll.
    function scrollPassageFor(number, part) {
        // The active reading tab supplies its own JSON passage and word budget.
        // Other content, such as a show's slides, has no chapter passage to read.
        const reading = root.adapter ? String(root.adapter.contentType || "") : ""
        if (!root.book || !root.adapter || (reading !== "table" && reading !== "scripture"))
            return null
        root.syncReadingWordBudget()   // the walk's budget, read where the walk begins
        return root.readingPagesFromChapter(number, part)
    }
    // EVERY PICK IN SCROLL MODE (a double-click, Play / Enter, a ‹ › stage; Table and
    // Scripture alike) goes out through here: ONE commit that carries the passage,
    // never a slide with the passage following. False where there is no passage to
    // read (Scroll off, or content that has none): the caller sends the plain slide.
    property int lastPassageMs: 0
    function sendScrollPick(ownerRef, slides, slideIndex, rememberOutput, rememberIndex, number, part) {
        const tPassage0 = Date.now()
        const passage = LiveOutputService.scrollMode
            ? root.scrollPassageFor(Number(number), Number(part)) : null
        root.lastPassageMs = Date.now() - tPassage0
        if (!passage)
            return false
        LiveOutputService.stagePassagePick(ownerRef, slides, slideIndex,
                                           passage.pages, passage.index)
        root.scrollPages = passage.pages
        root.rememberPick(rememberOutput, rememberIndex, number, part, true)
        return true
    }
    function ensureScrollSource() {
        if (root.scrollSourced || !root.scrollPiece)
            return
        const ours = LiveOutputService.live
            ? LiveOutputService.onAirTitle === root.lineStepOwnerRef
            : LiveOutputService.stagedIsOurs(root.lineStepOwnerRef)
        if (!ours)
            return
        const source = root.scrollPassageFor(root.scrollPiece.number, root.scrollPiece.part)
        if (!source)
            return
        root.scrollSourced = true
        root.lastFollowedScrollChar = -1
        root.followRangeIndex = null
        root.scrollPages = source.pages
        LiveOutputService.setReadingTextSource(root.lineStepOwnerRef, source.pages, source.index)
    }
    // passageSourced: the pick already sent its passage together with the slide.
    function rememberPick(output, index, number, part, passageSourced) {
        root.scrollOutput = output
        root.scrollIndex = index
        root.scrollPiece = { number: Number(number), part: Number(part) }
        root.scrollSourced = !!passageSourced
        root.followedScrollPiece = ""
        root.lastFollowedScrollChar = -1
        root.followRangeIndex = null
        if (passageSourced)
            return
        // In Scroll, a click shows the chapter text from the clicked paragraph on, in
        // the template's box at the budget size, not the slide's own split.
        if (LiveOutputService.scrollMode)
            root.ensureScrollSource()
        else if (!output)
            pickSetFill.restart()   // slide mode: the set a step needs, after the tile
    }
    function fillPickSet() {
        if (root.scrollOutput || !root.scrollPiece || LiveOutputService.scrollMode
                || !root.book || !root.adapter)
            return
        const set = root.chapterOutputSlides()
        if (set.length === 0)
            return
        const at = set.findIndex((slide) => (slide.parts || []).some(
            (p) => Number(p.number) === Number(root.scrollPiece.number)
                   && Number(p.partIndex ?? 0) === Number(root.scrollPiece.part)))
        // Only if this is still the pick (a second click may have landed meanwhile).
        if (at < 0)
            return
        root.scrollOutput = set
        root.scrollIndex = at
    }
    Timer {
        id: pickSetFill
        interval: 0
        repeat: false
        onTriggered: root.fillPickSet()
    }
    function applyScrollMode() {
        if (!root.scrollPiece)
            return
        const ours = LiveOutputService.live
            ? LiveOutputService.onAirTitle === root.lineStepOwnerRef
            : LiveOutputService.stagedIsOurs(root.lineStepOwnerRef)
        if (!ours)
            return
        if (LiveOutputService.scrollMode) {
            root.scrollSourced = false
            root.ensureScrollSource()
        } else {
            const stored = !!root.scrollOutput
            const set = root.scrollOutput || root.chapterOutputSlides()
            if (set.length === 0)
                return
            root.scrollOutput = set
            // THE VERSE OR PARAGRAPH THE SCREEN IS ON, not the first one of its scroll page: a page holds several, and
            // switching to Slide went back to the top one (verse 4 on screen came out as verse 2).
            let piece = root.scrollPiece
            if (root.scrollSourced && root.scrollPages.length > 0) {
                const passage = LiveOutputService.readingPassageChar()
                const at = passage >= 0
                    ? root.pieceAtChapterOffset(Number(root.scrollPages[0].start ?? 0) + passage) : null
                if (at)
                    piece = { number: Number(at.number), part: Number(at.partIndex) }
            }
            let index = set.findIndex((slide) => (slide.parts || []).some(
                (p) => Number(p.number) === Number(piece.number)
                       && Number(p.partIndex ?? 0) === Number(piece.part)))
            if (index < 0)
                index = stored ? root.scrollIndex : 0
            root.scrollSourced = false
            root.scrollIndex = index
            root.scrollPiece = piece
            // The pick is now that piece, under its own reference: left as the old one, this tab no longer knew the
            // screen as its own, and the Scroll button greyed out with no way back.
            root.lineStepOwnerRef = root.adapter.reference(root.book.name, root.chapterNumber, [piece.number])
            LiveOutputService.stageSlideSet(root.lineStepOwnerRef, set, index)
        }
        root.refreshLiveFlowSlide()
    }
    Connections {
        target: LiveOutputService
        function onLineStepPending(direction) { root.ensureScrollSource() }
        function onScrollModeChanged() { root.applyScrollMode() }
        function onReadingScrollChanged() { root.followScrollWalk() }
        function onReadingPageChanged() { root.followScrollWalk() }
    }

    property string followedScrollPiece: ""
    property int lastFollowedScrollChar: -1
    // The chapter offsets of the piece the walk is on, and the index they belong to: while the walk stays inside it
    // there is nothing to look up. followScrollWalk runs on EVERY glide tick (about a dozen per step) and used to
    // search the chapter each time — the single largest cost of a step in the soak (8 s of 3 minutes).
    property int followRangeFrom: -1
    property int followRangeTo: -1
    property var followRangeIndex: null
    function followScrollWalk() {
        if (!EngineBridge.perfProbe) {
            root.followScrollWalkInner()
            return
        }
        const t0 = EngineBridge.perfNow()
        root.followScrollWalkInner()
        EngineBridge.perfNote("ReferencePane.followScrollWalk", EngineBridge.perfNow() - t0)
    }
    function followScrollWalkInner() {
        if (!root.scrollSourced || root.scrollPages.length === 0 || !root.followSelectorMoves)
            return
        // ONLY THIS TAB'S OWN WALK MOVES ITS LIST. Another thing taken since (a show's slide, the other tab's passage) is
        // the shared reading state now, and its character position means nothing in this chapter — read against it, the
        // list ran off to the far end.
        if (String(LiveOutputService.readingSetName ?? "") !== root.lineStepOwnerRef)
            return
        const probe = EngineBridge.perfProbe
        const tp = probe ? EngineBridge.perfNow() : 0
        const passage = LiveOutputService.readingPassageChar()
        if (probe)
            EngineBridge.perfNote("follow.readingPassageChar", EngineBridge.perfNow() - tp)
        if (passage < 0 || passage === root.lastFollowedScrollChar)
            return
        const origin = Number(root.scrollPages[0].start ?? 0)
        const at = origin + passage
        if (root.followRangeIndex !== null && root.followRangeIndex === root.chapterPassageIndex
                && at >= root.followRangeFrom && at < root.followRangeTo) {
            root.lastFollowedScrollChar = passage
            return
        }
        const piece = root.pieceAtChapterOffset(at)
        if (!piece)
            return
        root.followRangeFrom = piece.from
        root.followRangeTo = piece.to
        root.followRangeIndex = root.chapterPassageIndex
        root.lastFollowedScrollChar = passage
        const sig = piece.number + "|" + piece.partIndex
        if (sig === root.followedScrollPiece)
            return
        EngineBridge.log("info", "ScrollFollow",
            "walk moved to paragraph " + piece.number + " part=" + piece.partIndex
            + " (was " + (root.followedScrollPiece || "none") + ")"
            + " passageChar=" + passage + " pageOrigin=" + origin
            + " chapterOffset=" + (origin + passage)
            + " readingPage=" + LiveOutputService.readingPage + "/" + root.scrollPages.length
            + " selectedBefore=" + JSON.stringify(root.selected))
        root.followedScrollPiece = sig
        const tc = probe ? EngineBridge.perfNow() : 0
        root.selected = [piece.number]
        root.anchorVerse = piece.number
        if (probe)
            EngineBridge.perfNote("follow.select", EngineBridge.perfNow() - tc)
        const tr = probe ? EngineBridge.perfNow() : 0
        root.centerRow(piece.number, piece.partIndex)
        if (probe)
            EngineBridge.perfNote("follow.centerRow(call)", EngineBridge.perfNow() - tr)
        const to = probe ? EngineBridge.perfNow() : 0
        root.followOutputReference(piece.number)
        if (probe)
            EngineBridge.perfNote("follow.outputReference", EngineBridge.perfNow() - to)
    }

    // THE OUTPUTS' REFERENCE LABEL MOVES WITH THE WALK ("Genesis 1:5" when the screen is on verse 5, not the pick's "1:1"):
    // only while this pane's own pick is the one on air or staged.
    function followOutputReference(number) {
        if (!root.book || !root.adapter || root.lineStepOwnerRef === "")
            return
        const ours = (root.adapter.liveIsOurs && root.adapter.liveIsOurs(root.lineStepOwnerRef))
                  || (root.adapter.stagedIsOurs && root.adapter.stagedIsOurs(root.lineStepOwnerRef))
        if (!ours)
            return
        const ref = String(root.adapter.reference(root.book.name, root.chapterNumber, [Number(number)]) || "")
        if (ref !== "")
            LiveOutputService.setWalkReference(ref, String(number))
    }

    function playSlideAt(index) {
        const hit = root.outputSlideAt(index)
        if (!hit)
            return false
        root.lineStepOwnerRef = root.referenceText
        const piece = (root.previewSlides[index].parts || [])[0]
        if (!root.sendScrollPick(root.referenceText, hit.output, hit.index, hit.output, hit.index,
                                 piece.number, piece.partIndex ?? 0)) {
            LiveOutputService.stageSlideSet(root.referenceText, hit.output, hit.index)
            root.rememberPick(hit.output, hit.index, piece.number, piece.partIndex ?? 0)
        }
        root.refreshLiveFlowSlide()
        return true
    }

    function stageOutputPart(number, partIndex) {
        if (!root.book || !root.adapter)
            return false
        root.adoptOwnScrollMode()
        const pickT0 = Date.now()
        const kind = root.adapter.contentType
        if (kind !== "" && !OutputListModel.activeStyleAllows(kind)) {
            EventBus.notify(qsTr("%1 is switched off in this output's style.").arg(root.adapter.tabLabel),
                            "warning", qsTr("On air"), "live.style.gate")
            return false
        }
        // A CLICK ON A PARAGRAPH IS A JUMP: fit this page's own auto-size.
        LiveOutputService.noteOperatorJump()
        const part = Number(partIndex ?? 0)
        // ...and the pane already shows this piece: the follow must not take the
        // list back to the paragraph's head row (see followLiveStep).
        root.operatorPiece = { number: Number(number), part: part }
        const tBuilt0 = Date.now()
        const picked = root.buildSlides()
        const buildMs = Date.now() - tBuilt0
        let pickedSlide = null
        for (const slide of picked) {
            if ((slide.parts || []).some((p) => Number(p.number) === Number(number)
                                               && Number(p.partIndex ?? 0) === part)) {
                pickedSlide = slide
                break
            }
        }
        root.lineStepOwnerRef = root.adapter.reference(root.book.name,
                                                       root.chapterNumber,
                                                       [Number(number)])
        if (!pickedSlide)
            return false
        // Scroll is already decided: the pick goes out once, carrying its passage.
        const tSend0 = Date.now()
        root.lastPassageMs = 0
        if (!root.sendScrollPick(root.lineStepOwnerRef, [pickedSlide], 0, null, 0, number, part)) {
            LiveOutputService.stageSlideSet(root.lineStepOwnerRef, [pickedSlide], 0)
            root.rememberPick(null, 0, number, part)
        }
        const sendMs = Date.now() - tSend0
        const tFollow0 = Date.now()
        root.refreshLiveFlowSlide()
        const pickMs = Date.now() - pickT0
        // Where a double-click's time goes (the engine.log line is what the selftests and a report read).
        EngineBridge.log("info", "PickCost", kind + " " + number + " total=" + pickMs + "ms build=" + buildMs
                         + "ms send=" + sendMs + "ms (passageJs=" + root.lastPassageMs + "ms) follow="
                         + (Date.now() - tFollow0) + "ms mode=" + (LiveOutputService.scrollMode ? "scroll" : "slide"))
        return true
    }

    // ---- The wall's ‹ ›: is THIS tab the one that can step the tile? --------
    property string wallStepperId: ""
    function refreshWallStepper() {
        const id = root.adapter && root.adapter.contentType ? root.adapter.contentType : ""
        if (id === "" || !root.adapter.stagedIsOurs) {
            if (root.wallStepperId !== "")
                LiveOutputService.setWallStepper(root.wallStepperId, false)
            return
        }
        root.wallStepperId = id
        const ref = root.lineStepOwnerRef !== "" ? root.lineStepOwnerRef : root.referenceText
        const ours = (root.adapter.liveIsOurs && root.adapter.liveIsOurs(ref))
                  || (root.adapter.stagedIsOurs && root.adapter.stagedIsOurs(ref))
        LiveOutputService.setWallStepper(id, ours)
    }
    onReferenceTextChanged: root.refreshWallStepper()
    Connections {
        target: LiveOutputService
        function onLiveChanged() { root.refreshWallStepper() }
        function onStagedChanged() { root.refreshWallStepper() }
        function onOnAirChanged() { root.refreshWallStepper() }
    }

    // ---- Bibles ----------------------------------------------------------------------------------------------------
    LibrarySidebar {
        id: sidebar
        height: parent.height
        // A row rail needs more room than a list of Bible names.
        defaultWidth: root.hasSidebarRows ? 200 : 150
        minWidth: 120
        maxWidth: 320

        // A tab with fixed sections draws them with the SHARED row component — the same
        // LibrarySidebar + SidebarRow the Shows categories, Media folders and Functions rail use.
        Column {
            id: sectionRail
            visible: root.hasSidebarRows
            x: 8; y: 8
            width: parent.width - 16
            spacing: 2
            // A SHORT PANEL WITH A SOURCE LIST UNDER THE RAIL (Scripture): the rows close up so that list keeps at
            // least one row. (134 = the margins, its heading, one source row and the add button.)
            readonly property int rowHeight: !sidebar.sourceListShown || root.sidebarRows.length === 0 ? 34
                : Math.max(26, Math.min(34, Math.floor((sidebar.height - 134) / root.sidebarRows.length) - 2))

            Repeater {
                model: root.sidebarRows

                delegate: SidebarRow {
                    required property var modelData

                    width: parent.width
                    height: sectionRail.rowHeight
                    flat: true
                    icon: modelData.icon !== undefined ? String(modelData.icon) : "folder"
                    label: String(modelData.label)
                    count: modelData.count !== undefined ? String(modelData.count) : ""
                    selected: root.activeSection === String(modelData.key)
                    onClicked: {
                        root.section = String(modelData.key)
                        // The browse section is the pair of columns it always was (the
                        // first of them); the others are one list, which stands where
                        // that pair did.
                        root.column = root.browseSections.indexOf(String(modelData.key)) >= 0 ? 0 : 1
                    }
                }
            }
        }

        // A tab may keep its source list UNDER the rail (Scripture's Bibles: the versions
        // are how its browse section is read, not a section of their own).
        readonly property bool sourceListShown: !root.hasSidebarRows
                                                || !!(root.adapter && root.adapter.sourceListWithRail)
        // A thin line and a small heading divide the sections from the sources under them.
        Item {
            id: sourcesHeader
            visible: sidebar.sourceListShown
            x: 8
            y: root.hasSidebarRows ? sectionRail.y + sectionRail.height + 10 : 8
            width: parent.width - 16; height: 27
            Rectangle { visible: root.hasSidebarRows; width: parent.width; height: 1; color: Theme.borderSubtle }
            SectionLabel {
                x: 12; anchors.bottom: parent.bottom; anchors.bottomMargin: 2
                text: (root.adapter && root.adapter.sidebarLabel) ? root.adapter.sidebarLabel
                                                                  : qsTr("Sources")
            }
        }

        Flickable {
            id: sourcesFlick
            objectName: "selfTestSourcesList-" + root.paneTag   // (the scroll probe scrolls it by name)
            visible: sidebar.sourceListShown
            x: 8; y: sourcesHeader.y + 34; width: parent.width - 16
            // A pane that offers no add action reclaims the strip those buttons used to sit in.
            height: Math.max(0, parent.height - y - (addActions.visible ? 48 : 0))
            clip: true
            contentHeight: sourceList.height
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: sourceList
                width: parent.width
                spacing: 4

                Repeater {
                    model: root.sources
                    delegate: Rectangle {
                        id: sourceRow
                        required property var modelData
                        readonly property bool active: modelData.id === root.sourceId
                        width: sourceList.width; height: 34; radius: 6
                        color: active ? Theme.accentSoft : "transparent"

                        HoverGlow {
                            anchors.fill: parent
                            radius: parent.radius
                            hovered: sourceHoverPA.hovered
                            glowColor: Theme.hoverBg
                        }

                        Rectangle { visible: sourceRow.active; x: 0; anchors.verticalCenter: parent.verticalCenter
                                    width: 3; height: 20; color: Theme.accent; radius: 1.5 }
                        IconGlyph {
                            x: 12; anchors.verticalCenter: parent.verticalCenter
                            name: "bible"
                            color: sourceRow.active ? Theme.accent : Theme.textSecondary
                            width: 14; height: 14
                            fit: true
                        }
                        Text {
                            x: 34; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 40
                            text: { root.probeEvals.source++; return sourceRow.modelData.name }   // (scroll-cost probe: the row's label binding)
                            color: sourceRow.active ? Theme.textPrimary : root.textDim
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily; font.pixelSize: 14
                        }
                        PositionHoverArea { id: sourceHoverPA; anchors.fill: parent; checkAncestors: false; showCursor: false }
                        TapHandler { onTapped: { root.column = 0; root.openSource(sourceRow.modelData.id) } }
                    }
                }

                Item {
                    visible: root.sources.length === 0
                    x: 4; width: parent.width - 8
                    height: hintText.implicitHeight

                    BusySpinner {
                        id: sidebarSpinner
                        visible: root.showReloading
                        width: 13; height: 13
                        thickness: 2
                        color: Theme.textMuted
                        y: Math.max(0, (hintText.implicitHeight - height) / 2)
                    }
                    Text {
                        id: hintText
                        x: sidebarSpinner.visible ? 19 : 0
                        width: parent.width - x
                        text: root.libraryHint()
                        color: Theme.textMuted
                        wrapMode: Text.Wrap
                        font.family: Theme.fontFamily; font.pixelSize: 13
                    }
                }
            }
        }

        // Many installed Bibles overflow the sidebar — a real (draggable,
        // click-to-jump) scrollbar, not wheel-only.
        AppScrollBar {
            flickable: sourcesFlick
            visible: sidebar.sourceListShown
            anchors.top: sourcesFlick.top
            anchors.bottom: sourcesFlick.bottom
            anchors.right: parent.right
            anchors.rightMargin: 2
        }

        Column {
            id: addActions
            // The pane's add actions are the ADAPTER's to offer (Scripture keeps its folder + add
            // buttons; a tab that supplies its own library offers none, so the column disappears
            // instead of showing two dead buttons).
            readonly property bool hasFolder: !!(root.adapter && root.adapter.addFolderLabel
                                                 && root.adapter.importFolder)
            readonly property bool hasNew: !!(root.adapter && root.adapter.importNew)
            visible: (hasFolder || hasNew) && sidebar.sourceListShown
            x: 8
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 8
            width: parent.width - 16
            spacing: 6

            // The bulk import's progress bar (this tab only shows it while a
            // folder import runs; adapters without importing() never do).
            Rectangle {
                id: importProgress
                readonly property bool bulk: !!(root.adapter && root.adapter.importing && root.adapter.importing())
                readonly property var stats: (root.adapter && root.adapter.progress) ? root.adapter.progress() : ({}).valueOf()
                readonly property int done: stats.done !== undefined ? stats.done : 0
                readonly property int total: stats.total !== undefined ? stats.total : 0
                readonly property real fraction: total > 0 ? Math.min(1, done / total) : 0

                visible: bulk
                width: parent.width
                height: bulk ? 22 : 0
                radius: 6
                color: Theme.windowBg
                border.color: Theme.border

                Rectangle {
                    x: 2; y: 2
                    width: Math.max(0, parent.width - 4) * importProgress.fraction
                    height: parent.height - 4
                    radius: 4
                    color: Theme.accent
                    Behavior on width { NumberAnimation { duration: 120 } }
                }
                Text {
                    anchors.centerIn: parent
                    text: importProgress.total > 0
                          ? qsTr("%1 / %2").arg(importProgress.done).arg(importProgress.total)
                          : ""
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily; font.pixelSize: 12
                }
            }

            SidebarAddButton {
                readonly property bool hasFolder: addActions.hasFolder
                visible: hasFolder
                enabled: !(hasFolder && root.adapter.importing && root.adapter.importing())
                width: parent.width
                text: {
                    if (!hasFolder)
                        return ""
                    if (root.adapter.importing && root.adapter.importing())
                        return qsTr("Importing…")
                    return root.adapter.addFolderLabel
                }
                onClicked: root.adapter.importFolder()
            }
            SidebarAddButton {
                readonly property bool hasNew: addActions.hasNew
                visible: hasNew
                width: parent.width
                // One install at a time: the button waits out a running import
                // (the service rejects a second one anyway).
                enabled: !(root.adapter && root.adapter.importing && root.adapter.importing())
                text: {
                    if (!hasNew)
                        return ""
                    return (root.adapter.addLabel ? root.adapter.addLabel : qsTr("Add"))
                }
                onClicked: {
                    if (hasNew)
                        root.adapter.importNew()
                }
            }
        }
    }

    // ---- Books ---------------------------------------------------------------------------------------------------------
    Rectangle {
        id: booksCol
        visible: root.showingSermons
        x: sidebar.width; y: 0
        width: root.booksColWidth; height: parent.height
        color: Theme.panelBg

        Flickable {
            id: booksFlick
            objectName: "selfTestBooksList-" + root.paneTag   // (the scroll probe scrolls it by name)
            anchors.fill: parent
            clip: true
            contentHeight: booksList.height + 8
            boundsBehavior: Flickable.StopAtBounds
            // Wheel-only before: no scrollbar on this column at all.

            Column {
                id: booksList
                x: 0; y: 4; width: parent.width - 8
                Repeater {
                    model: root.visibleBooks
                    delegate: Item {
                        id: bookRow
                        required property var modelData
                        // The SEARCH's own cursor wins while one is up (see bookCursor): the
                        // selector sits on a year without opening it.
                        readonly property bool active: root.bookCursor >= 0 && root.books[root.bookCursor]
                                                       ? modelData.id === root.books[root.bookCursor].id
                                                       : (root.book !== null && modelData.id === root.book.id)
                        width: booksList.width; height: 28
                        Rectangle {
                            anchors.fill: parent; anchors.margins: 2; radius: 4
                            color: bookRow.active ? Theme.activeBg : "transparent"
                            HoverGlow {
                                anchors.fill: parent
                                radius: parent.radius
                                hovered: bookHoverPA.hovered
                                glowColor: Theme.hoverBg
                            }
                            Rectangle { visible: bookRow.active; x: 0; y: 4; width: 2; height: parent.height - 8
                                        color: root.column === 0 ? Theme.accent : Theme.border }
                        }
                        Text {
                            x: 12; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 20
                            text: { root.probeEvals.book++; return bookRow.modelData.name }   // (scroll-cost probe: the row's label binding)
                            color: bookRow.active ? Theme.textPrimary : root.textDim
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily; font.pixelSize: 16
                        }
                        PositionHoverArea {
                            id: bookHoverPA
                            anchors.fill: parent
                            checkAncestors: false
                            showCursor: false
                            onClicked: {
                                const bi = root.books.findIndex((b) => b.id === bookRow.modelData.id)
                                if (root.searchMode) {
                                    root.openBook(bi, 0)
                                    root.bookCursor = bi
                                    root.chapterCursor = 0
                                    root.narrowMatches()
                                    return
                                }
                                root.column = 0
                                root.openBook(bi, 0)
                            }
                        }
                    }
                }
            }
        }
        AppScrollBar {
            flickable: booksFlick
            anchors.top: parent.top; anchors.bottom: parent.bottom
            anchors.topMargin: historyBar.visible ? historyBar.height + 2 : 2; anchors.bottomMargin: 2
            anchors.right: parent.right; anchors.rightMargin: 3
        }
        Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.border }
        SplitHandle {
            value: booksCol.width; minValue: 50; maxValue: 340
            onDragged: (v) => root.booksColWidth = v
            onResetRequested: root.booksColWidth = 150
        }
    }

    // ---- Chapters --------------------------------------------------------------------------------------------------------
    Rectangle {
        id: chaptersCol
        readonly property bool hasTitles: !!(root.book && root.book.chapterTitles && root.book.chapterTitles.length > 0)
        // Widened once, the first time there turn out to be names to show (a bare Bible chapter number needs far less room than a
        // sermon's title) - after that the user's own drag is what decides, same as every other column here.
        property bool widenedForTitles: false
        onHasTitlesChanged: if (hasTitles && !widenedForTitles && !root.chaptersWidthRemembered) { widenedForTitles = true; root.chaptersColWidth = 190 }
        visible: root.showingSermons
        x: booksCol.x + booksCol.width; y: 0
        width: root.chaptersColWidth; height: parent.height
        color: Theme.windowBg

        Flickable {
            id: chaptersFlick
            objectName: "selfTestChaptersList-" + root.paneTag   // (the scroll probe scrolls it by name)
            anchors.fill: parent
            clip: true
            contentHeight: chapterList.height + 8
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: chapterList
                x: 4; y: 4; width: parent.width - 8
                Repeater {
                    model: root.book ? root.book.chapters : []
                    delegate: Item {
                        id: chapterRow
                        required property int modelData
                        required property int index
                        readonly property string title: chaptersCol.hasTitles ? root.book.chapterTitles[chapterRow.index] : ""
                        readonly property bool active: root.chapterCursor >= 0
                                                       ? modelData === root.chapterCursor
                                                       : modelData === root.chapterNumber
                        width: chapterList.width; height: 28
                        Rectangle {
                            anchors.fill: parent; anchors.margins: 2; radius: 4
                            color: chapterRow.active ? Theme.activeBg : "transparent"
                            HoverGlow {
                                anchors.fill: parent
                                radius: parent.radius
                                hovered: chapterHoverPA.hovered
                                glowColor: Theme.hoverBg
                            }
                            Rectangle { visible: chapterRow.active; x: 0; y: 4; width: 2; height: parent.height - 8
                                        color: root.column === 1 ? Theme.accent : Theme.border }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: chaptersCol.hasTitles ? parent.left : undefined
                            anchors.leftMargin: chaptersCol.hasTitles ? 10 : 0
                            anchors.horizontalCenter: chaptersCol.hasTitles ? undefined : parent.horizontalCenter
                            width: chaptersCol.hasTitles ? parent.width - 18 - (chapterStar.visible ? 26 : 0) : undefined
                            text: { root.probeEvals.chapter++; return chapterRow.title !== "" ? chapterRow.title : chapterRow.modelData }   // (scroll-cost probe: the row's label binding)
                            elide: Text.ElideRight
                            color: chapterRow.active ? Theme.textPrimary : root.textDim
                            font.family: Theme.fontFamily; font.pixelSize: 16
                        }
                        // The star (The Table only): the Favourite section IS this list of stars.
                        Item {
                            id: chapterStar
                            z: 2
                            readonly property bool fav: {
                                root.userRevision
                                return chaptersCol.hasTitles && root.canFavourite
                                       && root.sermonIsFavourite(root.book ? root.book.id : "", chapterRow.modelData)
                            }
                            visible: chaptersCol.hasTitles && root.canFavourite
                                     && (fav || chapterHoverPA.hovered)
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24; height: 24

                            Rectangle {
                                anchors.fill: parent; radius: 5
                                color: starHover.hovered ? Theme.hoverBg : "transparent"
                            }
                            Text {
                                anchors.centerIn: parent
                                text: chapterStar.fav ? "\u2605" : "\u2606"
                                color: chapterStar.fav ? Theme.warning : Theme.textSecondary
                                font.pixelSize: 15
                            }
                            HoverHandler { id: starHover; cursorShape: Qt.PointingHandCursor }
                            TapHandler {
                                onTapped: {
                                    if (root.book)
                                        root.toggleSermonFavourite(root.book.id, chapterRow.modelData)
                                }
                            }
                        }

                        PositionHoverArea {
                            id: chapterHoverPA
                            anchors.fill: parent
                            checkAncestors: false
                            showCursor: false
                            onClicked: {
                                // IN A SEARCH: the same cascade one level down — the
                                // sermon opens and the answer narrows to it.
                                if (root.searchMode) {
                                    root.bookCursor = root.bookCursor >= 0 ? root.bookCursor : root.bookIndex
                                    root.chapterCursor = chapterRow.modelData
                                    root.openChapter(chapterRow.modelData, true)
                                    root.noteSermonUsed(root.book ? root.book.id : "", chapterRow.modelData)
                                    root.narrowMatches()
                                    root.contentPicked()
                                    return
                                }
                                root.column = 1
                                root.openChapter(chapterRow.modelData, true)
                                root.noteSermonUsed(root.book ? root.book.id : "", chapterRow.modelData)
                                root.contentPicked()
                            }
                        }
                    }
                }
            }
        }
        AppScrollBar {
            flickable: chaptersFlick
            anchors.top: parent.top; anchors.bottom: parent.bottom
            anchors.topMargin: 2; anchors.bottomMargin: 2
            anchors.right: parent.right; anchors.rightMargin: 3
        }
        Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.border }
        SplitHandle {
            value: chaptersCol.width; minValue: chaptersCol.hasTitles ? 100 : 40; maxValue: 420
            onDragged: (v) => root.chaptersColWidth = v
            onResetRequested: root.chaptersColWidth = chaptersCol.hasTitles ? 190 : 52
        }
    }

    // ---- A FIXED-SECTION TAB'S OWN LIST (The Table: History / Favourite / Frequently used) -----------------------------------
    // The years + sermons columns are one browsing pair, so a section that lists sermons ACROSS
    // years replaces both with this one list in their room; the paragraph column and the preview
    // keep the place they had.
    Rectangle {
        id: sectionCol
        visible: root.hasSidebarRows && !root.showingSermons
        x: sidebar.width; y: 0
        width: root.fullWidthSection ? parent.width - x - previewCol.width : root.sectionColWidth
        height: parent.height
        color: Theme.windowBg

        // ---- the History header: WHEN on the left, WHERE it goes on the right ----
        // One line of same-height, same-style controls; only Push wears the accent. A narrow pane
        // wraps the right half onto a second line instead of letting the two halves collide.
        // (The quick "Started now / Last 2 h / All day" buttons live in the app's top bar.)
        // ---- Favourite / Frequently used: just the day (History's header has Push, Auto, Make show besides) ----
        Item {
            id: listBar
            visible: root.listSection && root.activeSection !== "highlights"
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.rightMargin: 1
            height: visible ? 44 : 0
            Row {
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                SelectField {
                    width: root.searchSection ? 160 : 180
                    showLabel: false
                    boxHeight: 30
                    menuMaxHeight: 320
                    value: root.listDay === "all" ? qsTr("All dates") : root.dayName(Number(root.listDay))
                    options: {
                        const out = [{ label: qsTr("All dates  ·  %1").arg(root.allSectionRows.length), value: "all" }]
                        for (const d of root.listDayOptions) {
                            // (Search History: what the day's list will show inside the From – To time)
                            const count = !root.searchSection ? d.count
                                : root.allSectionRows.filter((r) => root.dayStartOf(root.listDateOf(r)) === d.start
                                                             && root.inSearchTime(root.listDateOf(r), d.start)).length
                            out.push({ label: qsTr("%1  ·  %2").arg(d.name).arg(count), value: String(d.start) })
                        }
                        return out
                    }
                    onValuePicked: (picked) => root.setListDay(picked)
                }
                SelectField {
                    visible: root.searchSection && root.listDay !== "all"
                    width: 84
                    showLabel: false
                    boxHeight: 30
                    menuMaxHeight: 300
                    options: root.timeOptions(false)
                    value: root.clockText(root.searchFromMin)
                    onValuePicked: (picked) => {
                        root.searchFromMin = Number(picked)
                        if (root.searchToMin >= 0 && root.searchToMin <= root.searchFromMin)
                            root.searchToMin = -1
                    }
                }
                Text {
                    visible: root.searchSection && root.listDay !== "all"
                    anchors.verticalCenter: parent.verticalCenter
                    text: "–"
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSm
                }
                SelectField {
                    visible: root.searchSection && root.listDay !== "all"
                    width: 84
                    showLabel: false
                    boxHeight: 30
                    menuMaxHeight: 300
                    options: root.timeOptions(true)
                    value: root.searchToMin < 0 ? qsTr("Now") : root.clockText(root.searchToMin)
                    onValuePicked: (picked) => {
                        const to = Number(picked)
                        root.searchToMin = to >= 0 && to <= root.searchFromMin ? -1 : to
                    }
                }
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.borderSubtle }
        }
        Item {
            id: historyBar
            visible: root.dayFiltering
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.rightMargin: 1
            readonly property int lineHeight: 44
            readonly property int controlHeight: 30
            readonly property bool wraps: filterGroup.width + sendGroup.width + 40 > width
            height: visible ? (wraps ? lineHeight * 2 - 6 : lineHeight) : 0

            // WHEN: the day, then the time window within it (Today = the current service).
            Row {
                id: filterGroup
                x: 10
                y: (historyBar.lineHeight - height) / 2
                spacing: 6

                SelectField {
                    id: dayField
                    anchors.verticalCenter: parent.verticalCenter
                    width: 160
                    showLabel: false
                    boxHeight: historyBar.controlHeight
                    menuMaxHeight: 320
                    value: root.effectiveDayName
                    options: {
                        const out = [{ label: qsTr("All dates  ·  %1").arg(root.historyAllRows.length), value: "all" }]
                        // Each day's count is what its list will show inside the From – To window.
                        for (const d of root.historyDays)
                            out.push({ label: qsTr("%1  ·  %2").arg(d.name).arg(root.windowCountOf(d.start)),
                                       value: String(d.start) })
                        return out
                    }
                    onValuePicked: (picked) => {
                        // Picking TODAY means "the current service": it rolls over with the From time, also on a
                        // later launch. (Through userSetWindow: in a following tab this is an override.)
                        root.userSetWindow({ followToday: String(picked) === String(root.dayStartOf(Date.now())),
                                             day: String(picked) })
                    }
                }

                // THE TIME FRAME: From 00:00 – To Now (or a time). Only for one day, not "All dates".
                SelectField {
                    visible: root.effectiveDay !== "all"
                    anchors.verticalCenter: parent.verticalCenter
                    width: 84
                    showLabel: false
                    boxHeight: historyBar.controlHeight
                    menuMaxHeight: 300
                    options: root.timeOptions(false)
                    value: root.clockText(root.historyFromMin)
                    onValuePicked: (picked) => {
                        const from = Number(picked)
                        // On a fixed date a window that ends before it starts runs to now; for Today
                        // (a service) an earlier end crosses midnight: 22:00 to 01:00.
                        const to = !root.followToday && root.historyToMin >= 0 && root.historyToMin <= from
                                   ? -1 : root.historyToMin
                        root.userSetWindow({ from: from, to: to })
                    }
                }
                Text {
                    visible: root.effectiveDay !== "all"
                    anchors.verticalCenter: parent.verticalCenter
                    text: "–"
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSm
                }
                SelectField {
                    visible: root.effectiveDay !== "all"
                    anchors.verticalCenter: parent.verticalCenter
                    width: 84
                    showLabel: false
                    boxHeight: historyBar.controlHeight
                    menuMaxHeight: 300
                    options: root.timeOptions(true)
                    value: root.historyToMin < 0 ? qsTr("Now") : root.clockText(root.historyToMin)
                    onValuePicked: (picked) => {
                        const to = Number(picked)
                        root.userSetWindow({ to: !root.followToday && to >= 0 && to <= root.historyFromMin ? -1 : to })
                    }
                }
            }

            // WHERE: what goes (all / none, a show of it), the variable, Auto, Push — chained
            // right to left from Push, all centred on this line (the second one when the bar wraps).
            Item {
                id: sendLine
                y: historyBar.wraps ? historyBar.lineHeight - 6 : 0
                width: parent.width
                height: historyBar.lineHeight
            }
            Item {
                id: sendGroup
                visible: false
                width: historyBar.width - allNoneButton.x
                height: 1
            }

            // Select all / none of the day's sermons (a quiet text action, not a box).
            Rectangle {
                id: allNoneButton
                anchors.right: showButton.left
                anchors.rightMargin: 4
                anchors.verticalCenter: sendLine.verticalCenter
                height: historyBar.controlHeight
                width: allNoneText.implicitWidth + 20
                radius: Theme.radiusMd
                color: "transparent"
                HoverGlow { anchors.fill: parent; radius: Theme.radiusMd; hovered: allNoneHover.hovered; glowColor: Theme.hoverBg }
                Text {
                    id: allNoneText
                    anchors.centerIn: parent
                    text: root.pickedSermonCount() === root.sectionRows.length ? qsTr("Select none") : qsTr("Select all")
                    color: allNoneHover.hovered ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSm
                }
                PositionHoverArea {
                    id: allNoneHover
                    anchors.fill: parent
                    checkAncestors: false
                    showCursor: true
                    onClicked: root.setAllSermonsPicked(root.pickedSermonCount() !== root.sectionRows.length)
                }
            }

            // WHERE it goes: the shared SelectField (a scrolling drop-down) over the variables a push can go to.
            SelectField {
                id: targetField
                anchors.right: autoRow.left
                anchors.rightMargin: 14
                anchors.verticalCenter: sendLine.verticalCenter
                width: 220
                showLabel: false
                boxHeight: historyBar.controlHeight
                menuMaxHeight: 300
                placeholder: qsTr("Send to a variable")
                // The chosen variable's own option label, so the list also tints it as the current one.
                value: {
                    if (!root.pushTarget)
                        return ""
                    for (const o of targetField.options)
                        if (o.value === String(root.pushTarget.id))
                            return o.label
                    return String(root.pushTarget.name)
                }
                options: {
                    void ListVariableService.revision
                    const out = []
                    for (const v of root.pushTargets()) {
                        const held = FunctionsVariables.isList(v) ? ListVariableService.entryCount(String(v.id)) : 0
                        out.push({ label: held > 0 ? qsTr("%1  \u00B7  %n entries", "", held).arg(String(v.name))
                                                   : String(v.name),
                                   value: String(v.id) })
                    }
                    return out
                }
                onValuePicked: (picked) => root.pushTargetId = picked
            }

            // AUTO: the variable keeps filling itself from this window (see setAutoPush / autoSync).
            Row {
                id: autoRow
                anchors.right: pushDayButton.left
                anchors.rightMargin: 14
                anchors.verticalCenter: sendLine.verticalCenter
                spacing: 6
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: qsTr("Auto")
                    color: root.autoPush ? Theme.textPrimary : Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSm
                }
                ToggleSwitch {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 36
                    height: 20
                    checked: root.autoPush
                    onToggled: root.setAutoPush(!root.autoPush)
                }
            }

            // Send the sermons switched on (and their picked paragraphs) to the target variable.
            Rectangle {
                id: pushDayButton
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: sendLine.verticalCenter
                height: historyBar.controlHeight
                width: Math.max(72, pushDayText.implicitWidth + 28)
                radius: Theme.radiusMd
                color: Theme.accent
                opacity: root.sectionRows.length > 0 && root.pickedSermonCount() > 0 ? 1 : 0.45
                HoverGlow { anchors.fill: parent; radius: Theme.radiusMd; hovered: pushDayHover.hovered; glowColor: Qt.alpha(Theme.controlInk, 0.12) }
                Text {
                    id: pushDayText
                    anchors.centerIn: parent
                    text: qsTr("Push %1").arg(root.pickedSermonCount())
                    color: Theme.controlInk
                    font.weight: Font.DemiBold
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSm
                }
                PositionHoverArea {
                    id: pushDayHover
                    anchors.fill: parent
                    enabled: root.sectionRows.length > 0 && root.pickedSermonCount() > 0
                    checkAncestors: false
                    showCursor: true
                    onClicked: root.pushToTarget()
                }
            }

            // MAKE A SHOW of it: the sermons switched on, each with the paragraphs left ON, laid out
            // by the tab's own slide splitting into one show in the Shows category "Converted history" that
            // opens on the Edit canvas.
            Rectangle {
                id: showButton
                anchors.right: targetField.left
                anchors.rightMargin: 14
                anchors.verticalCenter: sendLine.verticalCenter
                height: historyBar.controlHeight
                width: showButtonText.implicitWidth + 24
                radius: Theme.radiusMd
                color: "transparent"
                border.width: 1
                border.color: Theme.border
                opacity: root.sectionRows.length > 0 && root.pickedSermonCount() > 0 ? 1 : 0.45
                HoverGlow { anchors.fill: parent; radius: Theme.radiusMd; hovered: showHover.hovered; glowColor: Theme.hoverBg }
                Text {
                    id: showButtonText
                    anchors.centerIn: parent
                    text: qsTr("Make show")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textSm
                }
                PositionHoverArea {
                    id: showHover
                    anchors.fill: parent
                    enabled: root.sectionRows.length > 0 && root.pickedSermonCount() > 0
                    checkAncestors: false
                    showCursor: true
                    onClicked: root.buildShowFromReads()
                }
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.borderSubtle }
        }

        Flickable {
            id: sectionFlick
            objectName: "selfTestSectionList-" + root.paneTag
            anchors.top: historyBar.visible ? historyBar.bottom : listBar.visible ? listBar.bottom : parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            clip: true
            contentHeight: sectionList.height + 8
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: sectionList
                x: 4; y: 4; width: parent.width - 10
                spacing: 2

                // History (full width): a choice per sermon, with its paragraphs underneath.
                Repeater {
                    model: root.dayFiltering ? root.sectionRows : []   // (History's own rows: switches, paragraphs)

                    delegate: HistoryRow {
                        id: historyRow
                        required property var modelData
                        required property int index
                        objectName: "historyRow_" + root.paneTag + "_" + index   // (the VGR_HISTCLICK_TEST probe clicks it)
                        row: modelData
                        verses: !!root.adapter && String(root.adapter.contentType ?? "") === "scripture"
                        width: sectionList.width
                        current: root.book !== null && String(root.book.id) === String(modelData.bookId)
                                 && Number(root.chapterNumber) === Number(modelData.chapter)
                        picked: root.sermonPicked(modelData.key)
                        expanded: root.historyExpandedKey === String(modelData.key)
                        whenText: root.usedAtText(modelData.usedAt)
                        partsText: root.partsTextOf(modelData)
                        excludedCount: root.excludedCountOf(modelData)
                        paragraphs: historyRow.expanded ? root.paragraphsOf(modelData) : []
                        onPickToggled: root.setSermonPicked(modelData.key, !historyRow.picked)
                        onExpandToggled: root.historyExpandedKey = historyRow.expanded ? "" : String(modelData.key)
                        onPartToggled: (number) => root.togglePart(modelData, number)
                        onOpenRequested: root.openHistoryRow(modelData)
                        onPartOpenRequested: (number) => root.openHistoryPart(modelData, number)
                        onContextRequested: (x, y) => {
                            root.pushRow = modelData
                            pushMenu.model = root.pushMenuModel("one")
                            pushMenu.openAt(historyRow, x, y, root)
                        }
                    }
                }

                Repeater {
                    // (every other section — Favourite and Frequently used full width, filtered by their day)
                    model: root.dayFiltering ? [] : root.sectionRows

                    delegate: Item {
                        id: sermonRow
                        required property var modelData
                        readonly property bool current: root.book !== null && modelData.bookId !== undefined
                                                        && String(root.book.id) === String(modelData.bookId)
                                                        && Number(root.chapterNumber) === Number(modelData.chapter)
                        // A STARRED PARAGRAPH (carries `number`) vs a sermon row.
                        readonly property bool isPart: modelData.number !== undefined
                        // A HIGHLIGHT: drawn like a part, removed with its ✕ instead of a star.
                        readonly property bool isMark: modelData.highlight === true
                        // A SEARCH (Search History): the words, when, and a ✕.
                        readonly property bool isSearch: modelData.search === true
                        // The paragraphs the reader has been through in this sermon ("1, 2, 3-10") —
                        // History shows them under the citation, with how many are left OUT of a show.
                        readonly property string readLabel: {
                            root.userRevision
                            root.readRevision
                            if (isPart || root.activeSection !== "history"
                                    || !(root.adapter && root.adapter.readPartsLabel))
                                return ""
                            return String(root.adapter.readPartsLabel(String(modelData.bookId),
                                                                      Number(modelData.chapter)) || "")
                        }
                        // THE READ RUNS, from the tab's own record ([{ first, last, included,
                        // includedCount, excludedCount }]). Only rows inside a run can be switched.
                        readonly property var readRuns: {
                            root.userRevision
                            root.readRevision
                            if (sermonRow.isPart || root.activeSection !== "history" || !root.canReadToggle)
                                return []
                            return root.adapter.readParts(String(sermonRow.modelData.bookId),
                                                          Number(sermonRow.modelData.chapter)) || []
                        }
                        // EVERY paragraph of every run, one chip each: a run 23-30 is opened out so
                        // turning OFF the one in the middle is possible (and visible) at all.
                        readonly property var readNumbers: {
                            const out = []
                            for (const run of sermonRow.readRuns) {
                                const first = Number(run.first)
                                const last = Number(run.last)
                                if (!(first > 0) || !(last >= first))
                                    continue
                                for (let n = first; n <= last; ++n)
                                    out.push(n)
                            }
                            return out
                        }
                        readonly property int readOffCount: {
                            let off = 0
                            for (const run of sermonRow.readRuns)
                                off += Number(run.excludedCount ?? 0)
                            return off
                        }
                        // Opened out on a click of the \u201cParagraphs read\u201d line (not on the row
                        // itself: a click there opens the sermon). NEITHER the row nor this delegate
                        // owns that state: switching one paragraph re-publishes the record and the
                        // list's model is re-cut, so the open rows are kept on the pane, keyed by
                        // the row's own key, and the row re-opens where it was.
                        readonly property bool readOpen: root.readOpenRows[sermonRow.readKey] === true
                        readonly property string readKey: String(modelData.bookId) + ":" + String(modelData.chapter)
                        readonly property bool hasSub: isPart || readLabel !== ""
                        readonly property bool fav: {
                            root.userRevision
                            if (isPart)
                                return true     // it is in the list because it is starred
                            if (sermonRow.isSearch)
                                return false
                            return root.canFavourite
                                   && root.sermonIsFavourite(modelData.bookId, modelData.chapter)
                        }
                        width: sectionList.width
                        height: hasSub ? (sermonRow.readOpen ? 46 + readEditor.height + 4 : 46) : 32

                        Rectangle {
                            anchors.fill: parent; anchors.margins: 2; radius: 4
                            color: sermonRow.current ? Theme.activeBg
                                   : (sermonHover.hovered ? Theme.hoverBg : "transparent")
                        }
                        Text {
                            x: 10
                            y: sermonRow.hasSub ? 6 : (parent.height - height) / 2
                            width: parent.width - 10 - (starButton.visible ? 32 : 12) - (whenText.visible ? whenText.width + 8 : 0)
                            text: String(sermonRow.modelData.citation)
                            color: sermonRow.current ? Theme.textPrimary : root.textDim
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily; font.pixelSize: 15
                        }
                        // History rows say WHEN they were used: the time today, the day before that.
                        Text {
                            id: whenText
                            visible: (root.activeSection === "history" || sermonRow.isSearch)
                                     && sermonRow.modelData.usedAt !== undefined
                            anchors.right: parent.right
                            anchors.rightMargin: starButton.visible ? 32 : 12
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.usedAtText(sermonRow.modelData.usedAt)
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                        }
                        // A starred paragraph shows the start of its own words under the citation; a History
                        // row shows the paragraphs read, and how many of them are left out of a show.
                        Text {
                            id: readLineText
                            visible: sermonRow.hasSub
                            x: 10; y: 26
                            width: parent.width - 10 - 32
                            text: sermonRow.isPart ? String(sermonRow.modelData.text || "")
                                                   : qsTr("Paragraphs read: %1").arg(sermonRow.readLabel)
                                                     + (sermonRow.readOffCount > 0
                                                        ? " \u00b7 " + qsTr("%n off", "", sermonRow.readOffCount)
                                                        : "")
                            color: sermonRow.readNumbers.length > 0 ? root.textDim : Theme.textMuted
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily; font.pixelSize: 12
                        }
                        // The whole \u201cParagraphs read\u201d line opens the paragraph chips out (a click
                        // on the row's own line still opens the sermon). Only rows with reads get it.
                        PositionHoverArea {
                            z: 3
                            visible: sermonRow.hasSub && !sermonRow.isPart && sermonRow.readNumbers.length > 0
                            x: 0; y: 22
                            width: parent.width - 32
                            height: 24
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.toggleReadOpen(sermonRow.readKey)
                        }
                        // ONE CHIP PER READ PARAGRAPH: solid and legible when it goes on air, struck
                        // through when it does not. A run is opened out here for exactly this — the
                        // one in the middle of 23-30 is a paragraph of its own.
                        Item {
                            id: readEditor
                            visible: sermonRow.readOpen && sermonRow.readNumbers.length > 0
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.topMargin: 44
                            height: readFlow.height + 4

                            Flow {
                                id: readFlow
                                x: 10
                                width: parent.width - 20
                                spacing: 4

                                Repeater {
                                    model: sermonRow.readNumbers

                                    delegate: Rectangle {
                                        id: readChip
                                        required property var modelData
                                        readonly property int number: Number(modelData)
                                        readonly property bool on: {
                                            root.userRevision
                                            root.readRevision
                                            return root.adapter.isPartReadIncluded(
                                                       String(sermonRow.modelData.bookId),
                                                       Number(sermonRow.modelData.chapter), readChip.number)
                                        }

                                        z: 3
                                        width: Math.max(26, readChipText.implicitWidth + 12)
                                        height: 20
                                        radius: 4
                                        color: readChipHover.hovered ? Theme.hoverBg
                                               : (readChip.on ? Qt.alpha(Theme.chip, 0.45) : "transparent")
                                        border.width: 1
                                        border.color: readChip.on ? Qt.alpha(Theme.borderSubtle, 0.9)
                                                                  : Qt.alpha(Theme.borderSubtle, 0.45)

                                        Text {
                                            id: readChipText
                                            anchors.centerIn: parent
                                            text: String(readChip.modelData)
                                            color: readChip.on ? Theme.textSecondary : Theme.textMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: 11
                                            font.strikeout: !readChip.on
                                        }
                                        HoverHandler {
                                            id: readChipHover
                                            cursorShape: Qt.PointingHandCursor
                                        }
                                        TapHandler {
                                            onTapped: root.adapter.setPartReadIncluded(
                                                          String(sermonRow.modelData.bookId),
                                                          Number(sermonRow.modelData.chapter),
                                                          readChip.number, !readChip.on)
                                        }
                                    }
                                }
                            }
                        }
                        PositionHoverArea {
                            id: sermonHover
                            anchors.fill: parent
                            checkAncestors: false
                            // (a full-width list has no paragraph column beside it: its rows open where sermons are read)
                            onClicked: root.listSection ? root.openListRow(sermonRow.modelData)
                                     : sermonRow.isPart ? root.openFavouritePart(sermonRow.modelData)
                                                        : (root.activeSection === "history"
                                                           ? root.openHistoryRow(sermonRow.modelData)
                                                           : root.openSermonRow(sermonRow.modelData))
                        }
                        // Right-click a History row: push it (or all of today) into a list variable.
                        MouseArea {
                            anchors.fill: parent
                            enabled: root.canPush && root.activeSection === "history" && !sermonRow.isPart
                            acceptedButtons: Qt.RightButton
                            cursorShape: Qt.ArrowCursor
                            onClicked: (mouse) => {
                                root.pushRow = sermonRow.modelData
                                pushMenu.model = root.pushMenuModel("one")
                                pushMenu.openAt(sermonRow, mouse.x, mouse.y, root)
                            }
                        }
                        Item {
                            id: starButton
                            z: 2
                            visible: !sermonRow.isMark && !sermonRow.isSearch && (sermonRow.isPart || root.canFavourite)
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24; height: 24

                            Rectangle {
                                anchors.fill: parent; radius: 5
                                color: starHover.hovered ? Theme.hoverBg : "transparent"
                            }
                            Text {
                                anchors.centerIn: parent
                                text: sermonRow.fav ? "\u2605" : "\u2606"
                                color: sermonRow.fav ? Theme.warning : Theme.textSecondary
                                font.pixelSize: 15
                            }
                            HoverHandler { id: starHover; cursorShape: Qt.PointingHandCursor }
                            TapHandler {
                                onTapped: {
                                    if (sermonRow.isPart)   // un-star this paragraph
                                        root.adapter.setPartFavourite(String(sermonRow.modelData.bookId),
                                                                      Number(sermonRow.modelData.chapter),
                                                                      Number(sermonRow.modelData.number),
                                                                      Number(sermonRow.modelData.partIndex),
                                                                      Number(sermonRow.modelData.words),
                                                                      String(sermonRow.modelData.text || ""), false)
                                    else
                                        root.toggleSermonFavourite(sermonRow.modelData.bookId,
                                                                   sermonRow.modelData.chapter)
                                }
                            }
                        }
                        Item {
                            z: 2
                            visible: sermonRow.isMark || sermonRow.isSearch
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24; height: 24
                            Rectangle {
                                anchors.fill: parent; radius: 5
                                color: unmarkHover.hovered ? Theme.hoverBg : "transparent"
                            }
                            IconGlyph {
                                anchors.centerIn: parent
                                name: "close"
                                color: Theme.textSecondary
                                width: 10; height: 10
                            }
                            HoverHandler { id: unmarkHover; cursorShape: Qt.PointingHandCursor }
                            TapHandler {
                                onTapped: sermonRow.isSearch ? root.userApi.removeSearch(String(sermonRow.modelData.key))
                                                             : root.removeHighlightRow(sermonRow.modelData)
                            }
                        }
                    }
                }

                Text {
                    visible: root.sectionRows.length === 0
                    topPadding: 8       // (a Column places its children: an invisible one takes no room)
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: root.sectionEmptyText()
                    color: Theme.textMuted
                    font.family: Theme.fontFamily; font.pixelSize: Theme.textSm
                }
            }
        }
        AppScrollBar {
            flickable: sectionFlick
            anchors.top: parent.top; anchors.bottom: parent.bottom
            anchors.topMargin: 2; anchors.bottomMargin: 2
            anchors.right: parent.right; anchors.rightMargin: 3
        }
        Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.border }
    }

    // ---- Verses (or the search results) ---------------------------------------------------------------------------------------
    Rectangle {
        id: versesCol
        visible: !root.fullWidthSection
        x: root.showingSermons ? (chaptersCol.x + chaptersCol.width)
                               : (sectionCol.x + sectionCol.width)
        y: 0
        width: parent.width - x - previewCol.width; height: parent.height
        color: Theme.referenceContentBg

        ListView {
            id: versesFlick
            objectName: "selfTestVersesList-" + root.paneTag   // (the scroll probe scrolls it by name)
            anchors.fill: parent
            anchors.topMargin: root.crossTopInset
            anchors.bottomMargin: root.crossBottomInset
            visible: !root.searching && root.citationMatches.length === 0
            clip: true
            reuseItems: true
            model: root.mainRows
            boundsBehavior: Flickable.StopAtBounds
            // The row at the top of the list is part of the remembered place.
            onMovementEnded: root.touchReading()
            // A reported bug (double-clicking the first row threw the list to the end of the book
            // while the selector stayed on row 1) could not be reproduced. Any single jump over
            // a screen and a half is logged with the JS stack of whatever caused it, so the next
            // occurrence names its own culprit (grep ListMove in engine.log).
            property real lastLoggedY: 0
            onContentYChanged: {
                if (Math.abs(contentY - lastLoggedY) > 1.5 * height && !dragging && !moving)
                    EngineBridge.log("warn", "ListMove", "contentY " + lastLoggedY.toFixed(0) + " -> "
                                     + contentY.toFixed(0) + " of " + contentHeight.toFixed(0)
                                     + " selected=" + JSON.stringify(root.selected)
                                     + " stack=" + String(new Error().stack).replace(/\n/g, " | "))
                lastLoggedY = contentY
            }
            header: Item { height: 4 }
            footer: Item { height: 60 }
            delegate: Item {
                id: verseRow
                // LAYOUT PROBE (VGR_LAYOUT_TEST).
                Component.onCompleted: root.verseRowBuilds++
                Component.onDestruction: root.verseRowDrops++
                objectName: "selfTestVerseRow_" + Number(modelData.number)
                            + (continuation ? "-" + partIndex : "")
                required property var modelData
                required property int index
                readonly property bool continuation: modelData.continuation === true
                readonly property int verseNumber: Number(modelData.number)
                readonly property int partIndex: Number(modelData.partIndex ?? 0)
                readonly property bool isSplit: modelData.isSplit === true || continuation
                readonly property bool active: root.rowIsActive(verseNumber, partIndex, isSplit)
                readonly property string oneLine: { root.probeEvals.verse++; return verseRow.modelData.text.replace(/\s*\n+\s*/g, " ") }   // (scroll-cost probe: the row's text binding)
                readonly property bool marked: modelData.marked === true
                readonly property bool hasNote: modelData.hasNote === true
                property alias rowSource: verseSource   // (the harness fires the real click signals)
                // The open note editor stretches this one row to make room for itself.
                width: versesFlick.width - 8
                height: continuation ? 34 : (root.noteVerse === verseNumber ? 122 : 38)
                Rectangle {
                    anchors.fill: parent; anchors.margins: 1; radius: 4
                    color: verseRow.active ? Qt.alpha(Theme.accent, 0.24)
                           : verseRow.marked ? Qt.alpha(Theme.markedInk, 0.14)
                           : ListRows.stripeOverlay(verseRow.index)
                    border.width: verseRow.active ? 1.5 : 0
                    border.color: verseRow.active ? Qt.alpha(Theme.accentLight, 0.95) : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }
                    Behavior on border.color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }
                    Behavior on border.width { NumberAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }
                    HoverGlow {
                        anchors.fill: parent
                        radius: parent.radius
                        hovered: verseHover.hovered
                        glowColor: Theme.hoverBg
                    }
                }
                // A ROW SCROLLED OUT OF THE LIST IS NOT UNDER THE POINTER: the position-based hover knows nothing of the list's
                // clip, so a row far above the list lit its tooltip over the centre page.
                readonly property bool inView: verseRow.y + verseRow.height > versesFlick.contentY
                                               && verseRow.y < versesFlick.contentY + versesFlick.height
                PositionHoverArea {
                    id: verseHover
                    anchors.fill: parent
                    visible: verseRow.inView
                    checkAncestors: false   // (rows inside a Flickable; no hover-gated visibility in the chain)
                    clickEnabled: false     // the DragSource below owns verse clicks and drags
                }
                HoverDetail {
                    anchors.fill: parent
                    visible: verseRow.inView
                    alwaysDelay: true
                    title: verseRow.continuation
                           ? qsTr("%1-%2").arg(verseRow.verseNumber).arg(verseRow.partIndex)
                           : String(verseRow.verseNumber)
                    detail: verseRow.oneLine
                }
                // The verse number: the usual red, gold while the user has
                // marked this verse with a highlight or a note.
                Text {
                    x: verseRow.continuation ? 18 : 10; anchors.verticalCenter: parent.verticalCenter
                    width: 40; horizontalAlignment: Text.AlignRight
                    text: verseRow.continuation
                        ? qsTr("%1-%2").arg(verseRow.verseNumber).arg(verseRow.partIndex)
                        : verseRow.verseNumber
                    color: verseRow.marked ? Theme.markedInk : Theme.accent
                    font.family: Theme.fontFamily; font.pixelSize: 16; font.bold: true
                }
                Text {
                    x: verseRow.continuation ? 68 : 60
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - (verseRow.continuation ? 114 : 106)
                    text: root.canHighlight ? root.highlight(verseRow.oneLine) : verseRow.oneLine
                    color: Theme.textPrimary
                    wrapMode: Text.NoWrap
                    elide: Text.ElideRight
                    textFormat: root.canHighlight ? Text.StyledText : Text.PlainText
                    font.family: Theme.fontFamily; font.pixelSize: 16
                }
                DragSource {
                    id: verseSource
                    anchors.fill: parent
                    owner: root
                    payloadProvider: () => {
                        const p = root.dragPayload(verseRow.active ? root.selected : [verseRow.verseNumber])
                        return p ? { payload: p, label: p.items[0].name } : null
                    }
                    onActivated: (mods) => {
                        if (typeof verseSource === "undefined" || !verseSource)
                            return
                        const pane = verseSource.owner
                        if (!pane)
                            return
                        pane.forceActiveFocus()
                        pane.column = 2      // (the paragraph column)
                        if (verseRow.isSplit) {
                            pane.selectSubpart(verseRow.verseNumber, verseRow.partIndex)
                        } else {
                            pane.selectVerse(verseRow.verseNumber, (mods & Qt.ControlModifier) !== 0, (mods & Qt.ShiftModifier) !== 0)
                        }
                        // Already on air from this list: a plain click moves the output to this row too.
                        if (pane.singleClickLive && (mods & (Qt.ControlModifier | Qt.ShiftModifier)) === 0)
                            pane.pickRow(verseRow.verseNumber, verseRow.partIndex, verseRow.isSplit)
                        pane.contentPicked()
                    }
                    onOpened: {
                        if (typeof verseSource === "undefined" || !verseSource)
                            return
                        const pane = verseSource.owner
                        if (!pane)
                            return
                        if (pane.adapter && pane.adapter.contentType === "table")
                            EngineBridge.log("info", "TableRowDoubleClick",
                                "number=" + verseRow.verseNumber
                                + " partIndex=" + verseRow.partIndex
                                + " split=" + verseRow.isSplit)
                        pane.pickRow(verseRow.verseNumber, verseRow.partIndex, verseRow.isSplit)
                        pane.contentPicked()
                    }
                }
                // THE FAVOURITE STAR, beside the pencil (The Table only). It stars THIS piece — the
                // paragraph, or the sub-paragraph a long one is cut into — and nothing else: empty until
                // clicked, gold and filled once starred. A click saves the piece with the words-per-slide
                // it is cut at and the start of its text (TheTableService.setPartFavourite), so the
                // Favourite section reopens exactly it.
                Item {
                    id: favBtn
                    readonly property bool fav: root.partIsFavourite(verseRow.verseNumber, verseRow.partIndex)
                    visible: root.canFavouriteParts && !!root.book && (verseHover.hovered || fav)
                    x: parent.width - 60; y: 7
                    width: 24; height: 24
                    Rectangle {
                        anchors.fill: parent; radius: 5
                        color: "transparent"
                        HoverGlow {
                            anchors.fill: parent
                            radius: parent.radius
                            hovered: favHover.hovered
                            glowColor: Theme.hoverBg
                        }
                    }
                    Text {
                        anchors.centerIn: parent
                        text: favBtn.fav ? "★" : "☆"
                        color: favBtn.fav ? Theme.warning : Theme.textSecondary
                        font.pixelSize: 15
                    }
                    HoverHandler { id: favHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler {
                        onTapped: root.togglePartFavourite(verseRow.verseNumber, verseRow.partIndex,
                                                           verseRow.modelData.text)
                    }
                }
                Item {
                    id: noteBtn
                    readonly property bool editing: !verseRow.continuation && root.noteVerse === verseRow.verseNumber
                    visible: root.hasUserData && (verseHover.hovered || verseRow.hasNote || editing)
                    x: parent.width - 34; y: 7
                    width: 24; height: 24
                    Rectangle {
                        anchors.fill: parent; radius: 5
                        color: noteBtn.editing ? Theme.hoverBg : "transparent"
                        HoverGlow {
                            anchors.fill: parent
                            radius: parent.radius
                            hovered: noteHover.hovered
                            glowColor: Theme.hoverBg
                        }
                    }
                    IconGlyph {
                        anchors.centerIn: parent
                        name: "pencil"
                        color: noteBtn.editing || verseRow.hasNote ? Theme.markedInk : Theme.textSecondary
                        width: 11; height: 11
                    }
                    HoverHandler { id: noteHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: root.openNoteEditor(verseRow.verseNumber) }
                }
                // The note editor, open under its verse (one at a time).
                Rectangle {
                    visible: !verseRow.continuation && root.noteVerse === verseRow.verseNumber
                    x: 4; y: 40
                    width: parent.width - 8; height: 76
                    radius: 6
                    color: Theme.surface
                    border.color: Theme.border
                    TextInput {
                        id: noteInput
                        anchors.fill: parent; anchors.margins: 8
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily; font.pixelSize: 13
                        wrapMode: TextInput.Wrap
                        clip: true
                        onVisibleChanged: if (visible) {
                            text = root.markFor(verseRow.modelData.number).note || ""
                            forceActiveFocus()
                        }
                        Keys.onEscapePressed: root.noteVerse = 0
                        Keys.onReturnPressed: root.saveNoteDraft(text)
                    }
                    Text {
                        anchors.right: parent.right; anchors.bottom: parent.bottom; anchors.margins: 6
                        text: qsTr("Enter to save · Esc to close")
                        color: Theme.textMuted
                        font.family: Theme.fontFamily; font.pixelSize: 10
                    }
                }
            }
        }

        Item {
            id: resultsArea
            anchors.fill: parent
            clip: true

            ListView {
                id: hitsList
                objectName: "selfTestPaneHitList"   // (the pane-rows scenario reads it by name)
                visible: root.searching
                x: 0; y: 4; width: parent.width - 8; height: parent.height - 8
                clip: true
                model: root.searchResults
                boundsBehavior: Flickable.StopAtBounds
                header: Item {
                    width: hitsList.width
                    // The × that leaves search mode HOVERS over the rows in this corner
                    // (see searchCancel) - it must not move the list down: the results
                    // keep the position they always had (user call).
                    height: hitsHint.visible ? hitsHint.implicitHeight : 0
                    Text {
                    id: hitsHint
                    objectName: "selfTestPaneSearchHint-" + root.paneTag
                    visible: root.resolvedWords.some((w) => w.changed === true
                                                     || (w.candidates && w.candidates.length > 0))
                    width: parent.width - 12
                    leftPadding: 10
                    color: Theme.highlightInk
                    font.family: Theme.fontFamily; font.pixelSize: 13
                    elide: Text.ElideRight
                    text: root.resolvedWords.filter((w) => w.changed === true
                                                        || (w.candidates && w.candidates.length > 0))
                              .map((w) => (w.candidates && w.candidates.length > 0)
                                       ? w.typed + " \u2192 " + w.candidates.slice(0, 3).join(" \u00b7 ")
                                       : w.typed + " \u2192 " + w.resolved).join("   ")
                              + "   (Tab to accept)"
                    }
                }
                delegate: Item {
                    id: hitRow
                    required property var modelData
                    required property int index
                    objectName: "selfTestHitRow_" + index   // (the pane-rows scenario scrolls to it by name)
                    // The reference column gives the snippet room on a narrow pane: the
                    // results no longer span the whole window, so a fixed 260 px label
                    // would leave the match text a sliver (user call: long snippets must
                    // not crowd or clip).
                    readonly property real labelWidth: Math.min(220, Math.max(120, width * 0.30))
                    // The keyboard/hover cursor's row — same pattern as
                    // citationMatches' matchRow.active, just against hitCursor.
                    readonly property bool active: root.hitCursor === index
                    // LAYOUT PROBE (VGR_LAYOUT_TEST).
                    Component.onCompleted: root.hitRowBuilds++
                    Component.onDestruction: root.hitRowDrops++
                    width: hitsList.width
                    height: 32
                    Rectangle {
                        anchors.fill: parent; anchors.margins: 1; radius: 4
                        color: hitRow.active ? Qt.alpha(Theme.accent, 0.24) : "transparent"
                        border.width: hitRow.active ? 1.5 : 0
                        border.color: hitRow.active ? Qt.alpha(Theme.accentLight, 0.95) : "transparent"
                        HoverGlow {
                            anchors.fill: parent
                            radius: parent.radius
                            hovered: hitHover.hovered
                            glowColor: Theme.hoverBg
                        }
                    }
                    Text {
                        x: 10; y: 6; width: hitRow.labelWidth
                        text: (root.adapter && root.adapter.contentType === "table"
                               ? root.compactTableResultTitle(hitRow.modelData)
                               : hitRow.modelData.reference)
                              + (Number(hitRow.modelData.verse) > 0
                                 ? "  ·  ¶" + Number(hitRow.modelData.verse) : "")
                        color: Theme.textPrimary
                        elide: Text.ElideRight
                        font.family: Theme.fontFamily; font.pixelSize: 15
                    }
                    TextMetrics {
                        id: hitMetrics
                        font.family: Theme.fontFamily; font.pixelSize: 15
                        text: hitSnippet.collapsed
                    }
                    Text {
                        id: hitSnippet
                        objectName: "selfTestPaneHitSnippet"   // (the pane-highlight scenario reads the rendered row by name)
                        x: hitRow.labelWidth + 16; anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(60, parent.width - hitRow.labelWidth - 26)
                        color: root.textDim
                        elide: Text.ElideRight
                        textFormat: root.canHighlight ? Text.StyledText : Text.PlainText
                        font.family: Theme.fontFamily; font.pixelSize: 15
                        readonly property string collapsed: root.collapseSnippet(hitRow.modelData.snippet)
                        readonly property string shown: root.centeredSnippet(
                            hitSnippet.collapsed, width, hitMetrics.advanceWidth)
                        text: root.canHighlight ? root.highlight(shown) : shown
                    }
                    PositionHoverArea {
                        id: hitHover
                        anchors.fill: parent
                        checkAncestors: false
                        clickEnabled: false   // the TapHandler below owns clicks
                        onHoveredChanged: if (hitHover.hovered) root.hitCursor = hitRow.index
                    }
                    TapHandler {
                        onTapped: {
                            root.logSearch()
                            root.hitCursor = hitRow.index
                            root.goTo({ bookId: hitRow.modelData.bookId, chapter: hitRow.modelData.chapter,
                                        verseStart: hitRow.modelData.verse, verseEnd: hitRow.modelData.verse,
                                        matchText: searchInput.text })
                            root.contentPicked()
                        }
                        onDoubleTapped: {
                            root.hitCursor = hitRow.index
                            root.goTo({ bookId: hitRow.modelData.bookId, chapter: hitRow.modelData.chapter,
                                        verseStart: hitRow.modelData.verse, verseEnd: hitRow.modelData.verse,
                                        matchText: searchInput.text })
                            root.searching = false
                        }
                    }
                    HoverDetail {
                        anchors.fill: parent
                        alwaysDelay: true
                        title: root.adapter && root.adapter.contentType === "table"
                               ? root.compactTableResultTitle(hitRow.modelData)
                               : hitRow.modelData.reference
                                 + (Number(hitRow.modelData.verse) > 0 ? "  ·  ¶" + Number(hitRow.modelData.verse) : "")
                        detail: hitSnippet.collapsed
                    }
                }
                footer: Item {
                    width: hitsList.width
                    height: hitsEmpty.visible ? hitsEmpty.implicitHeight + 24 : 0
                    Text {
                        id: hitsEmpty
                        visible: root.searchResults.length === 0
                        x: 12; y: 10
                        // Clear of the scrollbar's strip on the right.
                        width: parent.width - 30
                        wrapMode: Text.WordWrap
                        text: root.exact && searchInput.text.trim() !== ""
                              ? qsTr("No exact match for “%1” — with the padlock on, the words must appear together, exactly as typed. Click the padlock to search loosely.").arg(searchInput.text.trim())
                              : (root.adapter ? root.adapter.searchHint : qsTr("Type words to find, then press Enter."))
                        color: Theme.textMuted
                        font.family: Theme.fontFamily; font.pixelSize: 14
                    }
                }
            }

            ListView {
                id: matchesList
                objectName: "selfTestPaneMatchList"   // (the pane-rows scenario scrolls it by name)
                visible: !root.searching && root.citationMatches.length > 0
                x: 0; y: 4 + root.crossTopInset; width: parent.width - 8
                height: parent.height - 8 - root.crossTopInset - root.crossBottomInset
                clip: true
                model: root.citationMatches
                boundsBehavior: Flickable.StopAtBounds
                delegate: Item {
                    id: matchRow
                    required property var modelData
                    required property int index
                    objectName: "selfTestMatchRow_" + index   // (the self-test hovers these by name)
                    readonly property bool active: root.matchCursor === index
                    // LAYOUT PROBE (VGR_LAYOUT_TEST).
                    Component.onCompleted: root.matchRowBuilds++
                    Component.onDestruction: root.matchRowDrops++
                    width: matchesList.width; height: 30
                    Rectangle {
                        anchors.fill: parent; anchors.margins: 1; radius: 4
                        color: matchRow.active ? Theme.chip : "transparent"
                        HoverGlow {
                            anchors.fill: parent
                            radius: parent.radius
                            hovered: matchHover.hovered
                            glowColor: Theme.hoverBg
                        }
                        Rectangle { visible: matchRow.active; x: 0; y: 4; width: 2; height: parent.height - 8
                                    color: root.column === 2 ? Theme.accent : Theme.border }
                    }
                    Text {
                        x: 10; anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 20
                        text: String(matchRow.modelData.cite !== undefined
                                     ? matchRow.modelData.cite : matchRow.modelData.label)
                        color: Theme.textPrimary
                        elide: Text.ElideRight
                        font.family: Theme.fontFamily; font.pixelSize: 15
                    }
                    // Position truth (PositionHoverArea), the codebase convention —
                    // also what the self-test can drive deterministically.
                    PositionHoverArea {
                        id: matchHover
                        anchors.fill: parent
                        checkAncestors: false
                        onHoveredChanged: {
                            if (hovered) {
                                peekClear.stop()
                                root.hoveredMatch = matchRow.index
                                root.matchCursor = matchRow.index
                            } else {
                                if (root.hoveredMatch === matchRow.index)
                                    root.hoveredMatch = -2
                                peekClear.stop()
                            }
                        }
                        // ONE CLICK OPENS THE RESULT (user call: a result is opened by
                        // a single click, not a double-click; the hover peek that the
                        // second click used to commit is gone).
                        onClicked: {
                            root.column = 2
                            root.hoveredMatch = -2
                            root.matchCursor = matchRow.index
                            root.takeMatch()
                        }
                    }
                }
            }

            // A way OUT of the pane's search that is always in the same place: the
            // corner of the results, above the list (user call: cancel search mode and
            // come back to the sermon list). The scrollbar keeps its own 12 px strip.
            Item {
                id: searchCancel
                objectName: "selfTestSearchCancel-" + root.paneTag
                visible: root.searching
                anchors.top: parent.top; anchors.right: parent.right
                anchors.topMargin: 6; anchors.rightMargin: 16
                width: 26; height: 26
                Rectangle {
                    anchors.fill: parent; radius: 13
                    color: cancelHover.hovered ? Theme.hoverBg : Qt.alpha(Theme.windowBg, 0.9)
                    border.color: Theme.border
                }
                IconGlyph {
                    anchors.centerIn: parent
                    name: "close"
                    color: Theme.textPrimary
                    width: 11; height: 11
                    fit: true
                }
                PositionHoverArea {
                    id: cancelHover
                    anchors.fill: parent
                    checkAncestors: false
                    onClicked: root.cancelSearch()
                }
                HoverDetail {
                    anchors.fill: parent
                    title: qsTr("Cancel search")
                    detail: qsTr("Back to the sermon list (Esc)")
                }
            }
        }

        Column {
            visible: root.sources.length === 0 && root.chapterVerses.length === 0
            anchors.centerIn: parent
            spacing: centreSpinner.visible ? 10 : 0

            BusySpinner {
                id: centreSpinner
                visible: root.showReloading
                anchors.horizontalCenter: parent.horizontalCenter
                width: 26; height: 26
                thickness: 2.5
                color: Theme.textMuted
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.libraryHint()
                color: Theme.textMuted
                font.family: Theme.fontFamily; font.pixelSize: 15
            }
        }

        AppScrollBar {
            flickable: root.searching ? hitsList
                    : (root.citationMatches.length > 0 ? matchesList : versesFlick)
            anchors.top: parent.top; anchors.bottom: parent.bottom
            anchors.topMargin: 2; anchors.bottomMargin: 44   // clear the floating chip/pill
            anchors.right: parent.right; anchors.rightMargin: 4
        }

        Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.border }

        // ---- the floating reference chip, bottom left: the reference alone, the source is the one
        // picked in the rail ----
        Rectangle {
            id: referenceChip
            visible: root.currentSource !== null && root.referenceText !== ""
            x: 12; y: parent.height - height - 12 - root.crossBottomInset
            height: 30
            width: Math.min(referenceTextMetrics.advanceWidth + 24,
                             Math.max(60, parent.width - (root.searching ? pill.width : searchPill.width) - 36))
            radius: 15
            color: Qt.alpha(Theme.windowBg, 0.9)
            border.color: Theme.border
            clip: true
            Text {
                id: referenceText
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                verticalAlignment: Text.AlignVCenter
                text: root.referenceText
                color: Theme.textPrimary
                font.family: Theme.fontFamily; font.pixelSize: 14
                elide: Text.ElideRight
            }
            TextMetrics {
                id: referenceTextMetrics
                font.family: Theme.fontFamily
                font.pixelSize: 14
                text: root.referenceText
            }
        }

        // ---- the floating search, bottom-right ----
        Rectangle {
            id: pill
            visible: root.searching
            x: parent.width - width - 12; y: parent.height - height - 12 - root.crossBottomInset
            height: 34; width: pillRow.width + 8; radius: 17
            color: Qt.alpha(Theme.windowBg, 0.9)
            border.color: Theme.border

            Row {
                id: pillRow
                anchors.centerIn: parent
                spacing: 2

                Item {   // search field, while searching
                    visible: root.searching
                    width: 220; height: 26
                    Rectangle { anchors.fill: parent; radius: 13; color: Theme.surface; border.color: Theme.border }
                    TextInput {
                        id: searchInput
                        objectName: "selfTestSearchBox-" + (root.adapter && root.adapter.contentType
                                                            ? root.adapter.contentType : "")
                        // Wider right margin: the chapter lock and the padlock sit
                        // at the field's far end.
                        anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 54
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily; font.pixelSize: 14
                        clip: true
                        onTextChanged: {
                            searchSettle.stop()      // (still typing)
                            pillDebounce.restart()
                        }
                        onAccepted: {
                            pillDebounce.stop()
                            root.logSearch()
                            if (root.hitCursor >= 0 && root.hitCursor < root.searchResults.length) {
                                const row = root.searchResults[root.hitCursor]
                                root.goTo({ bookId: row.bookId, chapter: row.chapter,
                                            verseStart: row.verse, verseEnd: row.verse, matchText: text })
                                root.searching = false
                            } else {
                                root.runSearch(text)
                            }
                        }
                        Keys.onDownPressed: root.stepHit(1)
                        Keys.onUpPressed: root.stepHit(-1)
                        Keys.onTabPressed: {
                            // Accept the engine's corrections: "thn freind" + Tab
                            // -> "then friend", then re-run with the fixed words.
                            if (!root.resolvedWords.some((w) => w.changed === true)) return
                            let fixed = text
                            for (const w of root.resolvedWords) {
                                if (w.changed !== true) continue   // spelled right: leave it
                                fixed = fixed.replace(new RegExp("\\b" + w.typed + "\\b", "i"),
                                                      String(w.resolved).split(/\s+/).join(" "))
                            }
                            text = fixed
                            pillDebounce.stop()
                            root.runSearch(fixed)
                        }
                        Keys.onEscapePressed: root.cancelSearch()
                    }
                    Timer {
                        id: pillDebounce
                        interval: 150
                        onTriggered: {
                            root.rememberWords()
                            root.runSearch(searchInput.text)
                        }
                    }
                    Text {
                        visible: searchInput.text === ""
                        anchors.verticalCenter: parent.verticalCenter; x: 12
                        // Locked, the hint names the scope — the field itself is
                        // where the user finds out what the search now covers.
                        text: (root.scopeLock && root.scopeName !== "")
                              ? qsTr("Search in %1").arg(root.scopeName)
                              : (root.adapter ? root.adapter.searchPlaceholder : qsTr("Search"))
                        color: root.scopeLock ? Theme.accent : Theme.textMuted
                        font.family: Theme.fontFamily; font.pixelSize: 14
                    }
                    Item {
                        id: pillScope
                        objectName: "selfTestChapterLock"
                                    + (root.adapter && root.adapter.contentType
                                       ? "-" + root.adapter.contentType : "")
                        visible: root.supportsChapterLock
                        anchors.right: parent.right; anchors.rightMargin: 30
                        anchors.verticalCenter: parent.verticalCenter
                        width: 20; height: 20
                        Rectangle {
                            anchors.fill: parent; radius: 10
                            color: root.scopeLock ? "#1d2a2f" : "transparent"
                            HoverGlow {
                                anchors.fill: parent
                                radius: parent.radius
                                hovered: scopeHover.hovered
                                glowColor: Theme.hoverBg
                            }
                        }
                        IconGlyph {
                            anchors.centerIn: parent
                            name: root.scopeLock ? "book" : "bookOpen"
                            color: root.scopeLock ? Theme.accent : Theme.textMuted
                            width: 12; height: 12
                            fit: true
                        }
                        PositionHoverArea {
                            id: scopeHover
                            anchors.fill: parent
                            checkAncestors: false
                            onClicked: root.toggleScopeLock()
                        }
                        HoverDetail {
                            anchors.fill: parent
                            title: qsTr("Chapter lock")
                            detail: root.scopeLock
                                    ? qsTr("Searching only the passage on screen")
                                    : qsTr("Searching everything — click to search just this passage")
                        }
                    }
                    Item {
                        id: pillLock
                        objectName: "selfTestExactLock"
                        anchors.right: parent.right; anchors.rightMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: 20; height: 20
                        Rectangle {
                            anchors.fill: parent; radius: 10
                            color: lockHover.hovered ? Theme.hoverBg : (root.exact ? Theme.accentSoft : "transparent")
                        }
                        IconGlyph {
                            anchors.centerIn: parent
                            name: root.exact ? "locked" : "unlocked"
                            color: root.exact ? Theme.accent : Theme.textMuted
                            width: 12; height: 12
                            fit: true
                        }
                        PositionHoverArea {
                            id: lockHover
                            anchors.fill: parent
                            checkAncestors: false
                            onClicked: root.toggleExact()
                        }
                        HoverDetail {
                            anchors.fill: parent
                            title: qsTr("Exact words")
                            detail: root.exact
                                    ? qsTr("Every typed word must match exactly")
                                    : qsTr("Fuzzy matching — click to require exact whole words")
                        }
                    }
                }

            }
        }

        // Closed, the search is one labelled pill; open, the field above takes its place. Closing it again is
        // the × in the results corner or Esc, so a press can never throw away what was typed by accident.
        AccentPill {
            objectName: "selfTestSearchPill"
            id: searchPill
            visible: !root.searching
            x: parent.width - width - 12; y: parent.height - height - 12 - root.crossBottomInset
            text: qsTr("Search")
            glyph: "search"
            onClicked: {
                root.searching = true
                root.searchResults = []
                if (searchInput.text === "" && root.wordSearchKey !== "")
                    searchInput.text = String(SettingsService.values[root.wordSearchKey] ?? "")
                searchInput.forceActiveFocus()
                searchInput.selectAll()
                root.runSearch(searchInput.text)
            }
        }

        // ---- Notes & highlights drawer (docs/specs/24 §User Data) — the pane's
        // own written-work ledger: every note in the source, most recently
        // touched first; a click jumps the picker straight to its passage.
        Rectangle {
            id: notesDrawer
            visible: root.notesOpen && root.hasUserData
            x: 10; y: 10
            width: Math.min(340, parent.width - 20); height: parent.height - 20
            radius: 8
            color: Theme.panelBg
            border.color: Theme.border

            Item {
                id: drawerHead
                x: 12; y: 10; width: parent.width - 24; height: 20
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: (root.adapter ? root.adapter.tabLabel : qsTr("Library")) + qsTr(" — notes")
                    color: Theme.textPrimary
                    font.family: Theme.fontFamily; font.pixelSize: 14; font.bold: true
                }
                Item {
                    id: drawerClose
                    anchors.right: parent.right; width: 20; height: 20
                    Rectangle { anchors.fill: parent; radius: 10; color: closeHover.hovered ? Theme.hoverBg : "transparent" }
                    IconGlyph { anchors.centerIn: parent; name: "ban"; color: Theme.textSecondary; width: 10; height: 10 }
                    HoverHandler { id: closeHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: root.notesOpen = false }
                }
            }

            Flickable {
                id: drawerFlick
                x: 12; y: 38; width: parent.width - 24; height: parent.height - 50
                clip: true
                contentHeight: drawerList.height
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: drawerList
                    width: parent.width
                    spacing: 4

                    Repeater {
                        model: root.notesRows
                        delegate: Item {
                            id: noteRowItem
                            required property var modelData
                            width: drawerList.width; height: noteText.implicitHeight + 26
                            Rectangle {
                                anchors.fill: parent; radius: 6
                                color: "transparent"
                                HoverGlow {
                                    anchors.fill: parent
                                    radius: parent.radius
                                    hovered: noteRowHover.hovered
                                    glowColor: Theme.hoverBg
                                }
                            }
                            Text {
                                id: noteText
                                x: 8; y: 8; width: parent.width - 16
                                text: noteRowItem.modelData.text
                                color: Theme.textPrimary
                                wrapMode: Text.Wrap
                                font.family: Theme.fontFamily; font.pixelSize: 13
                            }
                            Text {
                                x: 8; anchors.bottom: parent.bottom; anchors.bottomMargin: 6
                                text: noteRowItem.modelData.reference
                                color: Theme.markedInk
                                font.family: Theme.fontFamily; font.pixelSize: 11
                            }
                            HoverHandler { id: noteRowHover; cursorShape: Qt.PointingHandCursor }
                            TapHandler { onTapped: root.jumpToNote(noteRowItem.modelData) }
                        }
                    }

                    Text {
                        visible: root.notesRows.length === 0
                        width: parent.width
                        text: qsTr("No notes yet.\n\nHover a verse and press the pencil to write one.")
                        color: Theme.textMuted
                        wrapMode: Text.Wrap
                        font.family: Theme.fontFamily; font.pixelSize: 12
                    }
                }
            }
            AppScrollBar {
                flickable: drawerFlick
                anchors.top: drawerFlick.top; anchors.bottom: drawerFlick.bottom
                anchors.right: parent.right; anchors.rightMargin: 2
            }
        }
    }

    // ---- The other reading tab's line (see crossHit) ----------------------------------------------------------------------------
    Rectangle {
        id: crossRow
        objectName: "selfTestCrossRow-" + root.paneTag
        visible: root.crossHit !== null
        readonly property var hit: root.crossHit || ({})
        x: root.fullWidthSection ? sectionCol.x : versesCol.x
        width: previewCol.x - x - 1
        y: root.crossTopInset > 0 ? 0 : parent.height - height
        height: root.crossRowHeight
        z: 5
        color: Theme.referenceContentBg
        Rectangle {
            anchors.fill: parent; anchors.margins: 2; radius: 4
            color: root.crossActive ? Qt.alpha(Theme.accent, 0.24) : (crossHover.hovered ? Theme.hoverBg : Theme.chip)
            border.width: root.crossActive ? 1.5 : 0
            border.color: Theme.accent
        }
        Text {
            id: crossBadge
            x: 12; anchors.verticalCenter: parent.verticalCenter
            text: String(crossRow.hit.badge || "")
            color: Theme.highlightInk
            font.family: Theme.fontFamily; font.pixelSize: 12; font.bold: true; font.letterSpacing: 0.6
        }
        Text {
            anchors.left: crossBadge.right; anchors.leftMargin: 12
            anchors.right: crossAction.left; anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: String(crossRow.hit.label || "")
            color: Theme.textPrimary
            elide: Text.ElideRight
            textFormat: Text.PlainText
            font.family: Theme.fontFamily; font.pixelSize: 15; font.weight: Font.DemiBold
        }
        Text {
            id: crossAction
            anchors.right: parent.right; anchors.rightMargin: 14
            anchors.verticalCenter: parent.verticalCenter
            text: crossRow.hit.valid === false ? "" : (root.crossActive ? qsTr("Enter ↵ to open") : qsTr("Open"))
            color: root.crossActive ? Theme.textPrimary : Theme.textSecondary
            font.family: Theme.fontFamily; font.pixelSize: 13
        }
        PositionHoverArea {
            id: crossHover
            anchors.fill: parent
            checkAncestors: false
            onClicked: root.crossChosen()
        }
    }

    // ---- Preview + template + options -------------------------------------------------------------------------------------------
    Rectangle {
        id: previewCol
        anchors.right: parent.right
        width: root.previewColWidth; height: parent.height
        color: Theme.windowBg

        Rectangle { anchors.left: parent.left; width: 1; height: parent.height; color: Theme.border }

        Flickable {
            id: previewFlick
            anchors.top: parent.top; anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right
            anchors.leftMargin: 1
            anchors.rightMargin: 9
            contentWidth: width
            contentHeight: previewFlickContent.height
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: previewFlickContent
                width: previewFlick.width

                // The panel's wide button ("Use default template").
                component PanelButton: Rectangle {
                    id: btn
                    property string text: ""
                    signal clicked()
                    width: parent.width; height: 44; radius: 6
                    color: btnHover.hovered ? Theme.surface : Theme.windowBg; border.color: Theme.border
                    Text {
                        anchors.centerIn: parent
                        text: btn.text; color: Theme.textPrimary; font.family: Theme.fontFamily; font.pixelSize: 15
                    }
                    HoverHandler { id: btnHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: btn.clicked() }
                }

                // ---- the slide the engine builds for the picked verses: fixed size, driven by width alone ----
                Item {
                    width: parent.width
                    height: previewTile.height + 28   // 20 above (breathing room under the tab bar's search box) + 8 below

                    Rectangle {
                        id: previewTile
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 20
                        width: parent.width - 32
                        // the 16:9-ish design ratio, purely from width - never clamped by leftover height
                        height: StageGrid.heightForWidth(width)
                        color: "#000000"
                        clip: true
                        DesignPreview {
                            id: paneScrollTile
                            anchors.fill: parent
                            // Everything that decides what the Scroll tile shows (see syncTileScroll).
                            readonly property string scrollSyncKey: [root.visible, LiveOutputService.scrollMode,
                                root.tileWalkIsOurs, root.selected.join(","), root.referenceText, root.chapterNumber,
                                root.chapterVerses.length, root.centerPreviewFrame.layoutKey,
                                root.browseLook ? root.browseLook.top : -1].join("|")
                            onScrollSyncKeyChanged: Qt.callLater(root.syncTileScroll)
                            Component.onCompleted: Qt.callLater(root.syncTileScroll)
                            blocks: root.currentPreviewSlide ? root.currentPreviewSlide.blocks : root.preview.blocks
                            background: root.preview.background ?? "transparent"
                            animateLineSteps: LiveOutputService.scrollMode
                            walkOwner: root.lineStepOwnerRef
                            // ITS OWN SURFACE, like every output tile: it measures its own column and
                            // wrap, and turns the shared character position into ITS line the way the
                            // outputs and the engine do (flowscroll::LineForChar). Unnamed, it borrowed
                            // the reference output's line numbers and moved by lines that were not its own.
                            // (One key PER PANE: Scripture and The Table each keep a preview of their own box, and a
                            // column is seated from the box that asks — two panes sharing one key reseated it back
                            // and forth, a re-measure and a restage for every swap.)
                            readingStyleId: "reference-pane:" + root.adapter.optionsPrefix
                            objectName: "selfTestPanePreview" + root.adapter.optionsPrefix
                        }
                        Text {
                            visible: root.selected.length === 0
                            anchors.centerIn: parent
                            text: (root.adapter && root.adapter.pickHint) ? String(root.adapter.pickHint)
                                                                          : qsTr("Pick a verse")
                            color: Theme.textMuted
                            font.family: Theme.fontFamily; font.pixelSize: 14
                        }

                        // ---- PLAY / CLOSE for the centre page, on HOVER only ----
                        // Hover comes from the shared PositionHoverArea (the app's own pointer tracking, the same one
                        // every row and toolbar button here uses — Qt's raw hover is not what this window follows).
                        // The pair sits in the frame's bottom-right: PLAY raises this frame in the centre page, CLOSE
                        // puts the splash back. It is on screen only while the pointer is on the frame.
                        PositionHoverArea {
                            id: previewHover
                            anchors.fill: parent
                            showCursor: false
                            clickEnabled: false        // the presses belong to the two buttons
                        }

                        Row {
                            anchors.right: parent.right; anchors.bottom: parent.bottom
                            anchors.rightMargin: 8; anchors.bottomMargin: 8
                            spacing: 8
                            opacity: previewHover.hovered ? 1 : 0
                            visible: opacity > 0
                            Behavior on opacity { NumberAnimation { duration: 120 } }

                            // PLAY — show this frame big in the middle column.
                            Item {
                                id: centerPreviewPlay
                                objectName: "selfTestCenterPreview" + root.adapter.optionsPrefix
                                width: 38; height: 38

                                Rectangle {
                                    anchors.fill: parent
                                    radius: width / 2
                                    color: Qt.rgba(0, 0, 0, 0.62)
                                    border.width: 2
                                    border.color: root.centerPreviewOpen ? Theme.border : Theme.accent
                                }
                                IconGlyph {
                                    anchors.centerIn: parent
                                    name: "play"
                                    color: root.centerPreviewOpen ? Theme.textSecondary : Theme.controlInk
                                    width: 18; height: 18; fit: true
                                }
                                PositionHoverArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        if (!root.centerPreviewOpen)
                                            root.toggleCenterPreview()
                                        root.centerPreviewPlayed()   // a show / template covering the middle is closed first
                                    }
                                }
                            }

                            // CLOSE — put the splash back.
                            Item {
                                id: centerPreviewClose
                                objectName: "selfTestCenterPreviewClose" + root.adapter.optionsPrefix
                                width: 38; height: 38

                                Rectangle {
                                    anchors.fill: parent
                                    radius: width / 2
                                    color: Qt.rgba(0, 0, 0, 0.62)
                                    border.width: 2
                                    border.color: root.centerPreviewOpen ? Theme.accent : Theme.border
                                }
                                IconGlyph {
                                    anchors.centerIn: parent
                                    name: "close"
                                    color: root.centerPreviewOpen ? Theme.controlInk : Theme.textSecondary
                                    width: 14; height: 14
                                }
                                PositionHoverArea {
                                    anchors.fill: parent
                                    onClicked: if (root.centerPreviewOpen) root.toggleCenterPreview()
                                }
                            }
                        }
                    }
                }

                // ---- the template controls (the "Template" row, the note about old templates, the two buttons) ----
                Column {
                    visible: root.supportsTemplates && !root.optionsOpen
                    x: 10; width: parent.width - 20
                    spacing: 10

                    Rectangle {
                        width: parent.width; height: 56; radius: 6
                        color: Theme.windowBg; border.color: Theme.border
                        clip: true

                        Column {
                            x: 12; anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Text { text: qsTr("Template"); color: Theme.accent; font.family: Theme.fontFamily; font.pixelSize: 13 }
                            Text {
                                width: 150
                                text: root.templateRowText
                                color: root.effectiveTemplateId === "" ? Theme.textMuted : Theme.textPrimary
                                elide: Text.ElideRight
                                font.family: Theme.fontFamily; font.pixelSize: 16; font.weight: Font.DemiBold
                            }
                        }

                        Row {
                            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                            spacing: 0

                            // back to the default / the style's (only when this tab's own pick is showing)
                            Item {
                                visible: !root.usingDefaultTemplate && !root.templateFromOutputStyle
                                width: 36; height: 56
                                IconGlyph { anchors.centerIn: parent; name: "close"; color: clearHover.hovered ? Theme.textPrimary : Theme.textSecondary; width: 10; height: 10 }
                                HoverHandler { id: clearHover; cursorShape: Qt.PointingHandCursor }
                                TapHandler { onTapped: root.chooseTemplate("") }
                            }
                            // choose another scripture template
                            Item {
                                id: pickBtn
                                width: 36; height: 56
                                IconGlyph { anchors.centerIn: parent; name: "layoutTemplate"; color: pickHover.hovered ? Theme.textPrimary : Theme.textSecondary; width: 14; height: 14 }
                                HoverHandler { id: pickHover; cursorShape: Qt.PointingHandCursor }
                                TapHandler { onTapped: root.openTemplateMenu() }
                            }
                            // edit it on the Edit screen
                            Rectangle {
                                width: 46; height: 56; color: editHover.hovered ? Theme.hoverBg : Theme.windowBg
                                IconGlyph { anchors.centerIn: parent; name: "edit"; color: Theme.textPrimary; width: 14; height: 14 }
                            HoverHandler { id: editHover; cursorShape: Qt.PointingHandCursor }
                            // Edits the template the OUTPUT is rendering this tab's content with —
                            // the style's family template when it has one, else this tab's own pick.
                            TapHandler { onTapped: root.templateEditRequested(root.effectiveTemplateId) }
                            }
                        }
                    }

                    Text {
                        visible: root.selected.length > 0 && !root.preview.hasValues
                        width: parent.width
                        text: qsTr("You are using a template with no values!")
                        color: Theme.textSecondary; opacity: 0.85
                        wrapMode: Text.Wrap
                        font.family: Theme.fontFamily; font.pixelSize: 14
                    }

                    PanelButton {
                        visible: root.showUseDefaultTemplateButton && !root.usingDefaultTemplate && root.selected.length > 0 && !root.preview.hasValues
                        text: qsTr("Use default template")
                        onClicked: root.chooseTemplate("")
                    }
                }

                // ---- the options (the round button turns this on) ----
                Column {
                    id: optionsBody
                    visible: root.supportsTemplates && root.optionsOpen
                    x: 10; width: parent.width - 20

                Text {
                    x: 16; height: 26; verticalAlignment: Text.AlignVCenter
                    text: qsTr("SLIDE OPTIONS")
                    color: Theme.textMuted
                    font.family: Theme.fontFamily; font.pixelSize: 12; font.weight: Font.DemiBold; font.letterSpacing: 1.2
                }
                Rectangle {
                    x: 10; width: parent.width - 20; height: optionsColumn.height + 8
                    radius: 8; color: Theme.windowBg; border.color: Theme.border

                    Column {
                        id: optionsColumn
                        x: 14; y: 4; width: parent.width - 28
                        spacing: 0

                        component OptionToggle: Item {
                            id: opt
                            property string settingKey: ""
                            width: parent.width; height: 40
                            readonly property var def: SettingsService.definitions[opt.settingKey]
                            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.borderSubtle }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: opt.def ? opt.def.label : ""
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily; font.pixelSize: Theme.textSm
                            }
                            ToggleSwitch {
                                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                checked: root.options[opt.settingKey] === true
                                onToggled: SettingsService.setValue(opt.settingKey, !(root.options[opt.settingKey] === true))
                            }
                        }
                        // A number with - / + buttons: `step` per click, kept inside the engine's own range.
                        component OptionNumber: Item {
                            id: num
                            property string settingKey: ""
                            property int step: 1
                            width: parent.width; height: 40
                            readonly property var def: SettingsService.definitions[num.settingKey]
                            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.borderSubtle }
                            function nudge(delta) {
                                const next = Math.max(num.def.min, Math.min(num.def.max, Number(root.options[num.settingKey]) + delta))
                                if (next !== root.options[num.settingKey])
                                    SettingsService.setValue(num.settingKey, next)
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: num.def ? num.def.label : ""
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily; font.pixelSize: Theme.textSm
                            }
                            Row {
                                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                spacing: 6
                                Rectangle {
                                    width: 24; height: 24; radius: 6; color: minusHover.hovered ? Theme.hoverBg : Theme.surface; border.color: Theme.border
                                    Text { anchors.centerIn: parent; text: "−"; color: Theme.textPrimary; font.pixelSize: 15 }
                                    HoverHandler { id: minusHover; cursorShape: Qt.PointingHandCursor }
                                    TapHandler { onTapped: num.nudge(-num.step) }
                                }
                                Text {
                                    width: 40; horizontalAlignment: Text.AlignHCenter; anchors.verticalCenter: parent.verticalCenter
                                    text: root.options[num.settingKey] ?? ""
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily; font.pixelSize: Theme.textSm
                                }
                                Rectangle {
                                    width: 24; height: 24; radius: 6; color: plusHover.hovered ? Theme.hoverBg : Theme.surface; border.color: Theme.border
                                    Text { anchors.centerIn: parent; text: "+"; color: Theme.textPrimary; font.pixelSize: 15 }
                                    HoverHandler { id: plusHover; cursorShape: Qt.PointingHandCursor }
                                    TapHandler { onTapped: num.nudge(num.step) }
                                }
                            }
                        }                        // A setting with a few known values, as small pills on the
                        component OptionChoice: Item {
                            id: pick
                            property string settingKey: ""
                            width: parent.width; height: 40
                            readonly property var def: SettingsService.definitions[pick.settingKey]
                            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.borderSubtle }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - pickRow.width - 8
                                elide: Text.ElideRight
                                text: pick.def ? pick.def.label : ""
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily; font.pixelSize: Theme.textSm
                            }
                            Row {
                                id: pickRow
                                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                spacing: 4
                                Repeater {
                                    model: pick.def ? pick.def.choices : []
                                    delegate: Rectangle {
                                        id: pillChoice
                                        required property var modelData
                                        readonly property bool on:
                                            String(root.options[pick.settingKey]) === String(modelData.value)
                                        width: pillLabel.implicitWidth + 14; height: 24; radius: 6
                                        color: pillChoice.on ? Theme.accent
                                               : (pillHover.hovered ? Theme.hoverBg : Theme.surface)
                                        border.width: 1
                                        border.color: pillChoice.on ? Theme.accentLight : Theme.border
                                        Text {
                                            id: pillLabel
                                            anchors.centerIn: parent
                                            text: pillChoice.modelData.label
                                            color: pillChoice.on ? Theme.controlInk : Theme.textPrimary
                                            font.family: Theme.fontFamily; font.pixelSize: Theme.textSub
                                        }
                                        HoverHandler { id: pillHover; cursorShape: Qt.PointingHandCursor }
                                        TapHandler {
                                            onTapped: SettingsService.setValue(pick.settingKey, pillChoice.modelData.value)
                                        }
                                    }
                                }
                            }
                        }

                        OptionToggle { settingKey: root.adapter.optionsPrefix + ".verseNumbers" }
                        OptionToggle { settingKey: root.adapter.optionsPrefix + ".splitLongVerses" }
                        Column {
                            visible: root.options[root.adapter.optionsPrefix + ".splitLongVerses"] === true
                            width: parent.width
                            OptionNumber { settingKey: root.adapter.optionsPrefix + ".wordsPerSlide"; step: 5 }
                        }
                        // The speed of the centre page's Auto scroll button.
                        OptionNumber { settingKey: root.adapter.optionsPrefix + ".autoScrollSecs"; step: 1 }
                        // ---- THE READING STEP (Alt+Down / Alt+Up) ----
                        OptionNumber { settingKey: root.adapter.optionsPrefix + ".stepLines"; step: 1 }   // cursor frequency: lines per press
                        OptionNumber { settingKey: root.adapter.optionsPrefix + ".stepMs"; step: 10 }
                        OptionChoice { settingKey: root.adapter.optionsPrefix + ".stepEasing" }
                        }
                    }
            }

            // ---- the round options button - always present, part of the scroll flow ----
            Item {
                x: 10; width: parent.width - 20; height: 48 + 12   // 12 bottom breathing room, matching the old bottom margin

                // The round button that swaps the panel between the template and the options (the tune button).
                // Scripture-only chrome — The Table hides it (no scripture options apply).
                Item {
                    id: optionsButton
                    visible: root.supportsTemplates
                    anchors.right: parent.right; y: 0
                    width: 48; height: 48
                    // a soft shadow: two faint discs under the button
                    Rectangle { anchors.centerIn: parent; anchors.verticalCenterOffset: 3; width: parent.width + 6; height: width; radius: width / 2; color: "#26000000" }
                    Rectangle { anchors.centerIn: parent; anchors.verticalCenterOffset: 2; width: parent.width + 2; height: width; radius: width / 2; color: "#33000000" }
                    Rectangle {
                        anchors.fill: parent; radius: width / 2
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: root.optionsOpen ? (optionsHover.hovered ? Theme.accentLight : Theme.accent) : (optionsHover.hovered ? Theme.hoverBg : Theme.surface) }
                            GradientStop { position: 1.0; color: root.optionsOpen ? Theme.accent : Theme.surface }
                        }
                        border.width: 1
                        border.color: root.optionsOpen ? Theme.dangerLight : Theme.borderSubtle
                        IconGlyph { anchors.centerIn: parent; name: "sliders"; color: Theme.controlInk; fit: true; width: 22; height: 22 }
                    }
                    HoverHandler { id: optionsHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: root.optionsOpen = !root.optionsOpen }
                }
            }
        }
        }

        AppScrollBar {
            id: previewScrollBar
            flickable: previewFlick
            anchors.top: parent.top; anchors.bottom: parent.bottom; anchors.right: parent.right
            anchors.topMargin: 4; anchors.bottomMargin: 4; anchors.rightMargin: 3
        }
    }

    // The preview column is anchored to the right, so its OWN left edge - not its width - is what the user drags; the handle sits
    // outside it (a sibling, in root's coordinates) so it can report that edge's absolute position rather than a width.
    SplitHandle {
        value: root.width - previewCol.width; minValue: root.width - 560; maxValue: root.width - 260
        onDragged: (v) => root.previewColWidth = root.width - v
        onResetRequested: root.previewColWidth = Math.max(320, Math.min(420, root.width * 0.3))
    }

    // ---- the template chooser ------------------------------------------------------------------------------------------------------
    // A PICK (or "" = back to following the output style's template) changes the CENTRE PREVIEW only: it is the tab's own
    // setting, which SlideBuilder::templateId reads before the style's. The outputs draw with their style's template and
    // never see it.
    function chooseTemplate(key) {
        root.adapter.setTemplate(key)
    }
    function openTemplateMenu() {
        // This tab's own kind of template only.
        templatePicker.templates = TemplateLibraryService.choices(root.adapter.contentType)
        templatePicker.selectedKey = root.templateId
        templatePicker.open = true
    }
    TemplatePickerModal {
        id: templatePicker
        z: 30000
        contentType: root.adapter ? root.adapter.contentType : ""
        contentTypeLabel: root.adapter ? root.adapter.tabLabel : ""
        canEdit: true
        onApplied: (tpl) => {
            templatePicker.open = false
            root.chooseTemplate(tpl.key === root.adapter.defaultTemplateId() ? "" : tpl.key)
        }
        onEditRequested: (key) => {
            templatePicker.open = false
            root.templateEditRequested(key)
        }
        onCancelled: templatePicker.open = false
    }
    // ---- the arrow keys (from the Hotkeys map, never a local chord) ---------
    readonly property bool typingInField: {
        const w = Window.window
        const f = w ? w.activeFocusItem : null
        if (!f)
            return false
        // TextInput / TextEdit (and their Controls wrappers) expose both; a
        // ListView or a pane does not.
        return f.text !== undefined && f.cursorPosition !== undefined
    }
    readonly property bool keysMine: root.visible && !root.searching && !root.typingInField

    // ---- the selector across the panes ------------------------------------------
    property int column: 2
    readonly property bool searchMode: root.allMatches.length > 0 || root.citationMatches.length > 0
    property int bookCursor: -1
    property int chapterCursor: -1
    // The whole search answer, kept apart from what the results column shows: narrowing
    // by year/sermon is a view over it, so walking back widens it again.
    property var allMatches: []
    function narrowMatches() {
        const bookId = (root.bookCursor >= 0 && root.bookCursor < root.books.length)
                       ? root.books[root.bookCursor].id
                       : (root.book ? root.book.id : "")
        // A sermon picked in the citations column narrows to that sermon; 0 = the
        // whole year (clicking a year resets it).
        const ch = root.chapterCursor > 0 ? root.chapterCursor : 0
        let rows = root.allMatches
        if (bookId !== "")
            rows = rows.filter((r) => !r.ref || r.ref.bookId === bookId)
        if (ch > 0)
            rows = rows.filter((r) => !r.ref || Number(r.ref.chapter) === Number(ch))
        root.citationMatches = rows
        root.matchCursor = rows.length > 0 ? 0 : -1
        root.peekRow = 0
        if (rows.length > 0)
            root.peekSuggestion(0)
        else {
            root.peekIndex = -1
            root.peekVerses = []
        }
        if (matchesList)
            matchesList.positionViewAtBeginning()
    }
    function stepColumn(delta) {
        if (root.searchMode) {
            if (root.column !== 2 && root.column !== 3)
                root.column = 2
            if (delta < 0 && root.column === 3) {
                root.column = 2
                return true
            }
            if (delta > 0 && root.column === 2) {
                // ARRIVING ON THE VERSES takes the row the list is showing, so the pane
                // opens on something instead of an empty panel.
                if (root.matchCursor < 0 && root.citationMatches.length > 0)
                    root.stepMatch(1)
                root.column = 3
                return true
            }
            return false
        }
        // A section of The Table replaces the years + sermons pair with ONE list, so
        // there is no first column to step into there.
        const first = root.showingSermons ? 0 : 1
        const next = Math.max(first, Math.min(2, root.column + delta))
        if (next === root.column)
            return false
        root.column = next
        return true
    }
    function stepPeek(direction) {
        if (root.peekVerses.length === 0)
            return false
        const next = Math.max(0, Math.min(root.peekVerses.length - 1, root.peekRow + direction))
        if (next === root.peekRow)
            return false
        root.peekRow = next
        if (peekFlick)
            peekFlick.positionViewAtIndex(next, ListView.Contain)
        return true
    }
    function stepInColumn(direction) {
        if (root.stepCross(direction))
            return true
        if (root.searchMode) {
            if (root.column === 3)
                return root.stepPeek(direction)
            root.column = 2
            return root.stepMatch(direction)
        }
        if (!root.showingSermons && root.hasSidebarRows) {
            // The section's list is the one list on screen: stepping walks it and opens
            // each sermon as it goes, the way the years + sermons pair does.
            const rows = root.sectionRows
            if (rows.length === 0)
                return false
            const at = root.sectionSermonIndex()
            const next = Math.max(0, Math.min(rows.length - 1, at + direction))
            if (next === at)
                return false
            root.openSermonRow(rows[next])
            return true
        }
        if (root.column === 0) {
            const bi = root.bookIndex + direction
            if (bi < 0 || bi >= root.books.length)
                return false
            root.openBook(bi, 0)
            return true
        }
        if (root.column === 1)
            return root.stepChapter(direction, true)   // the end of the book is the end
        return root.step(direction)
    }

    Shortcut { action: "previousPassage"; enabled: root.keysMine; onActivated: root.stepInColumn(-1) }
    Shortcut { action: "nextPassage"; enabled: root.keysMine; onActivated: root.stepInColumn(1) }
    Shortcut {
        action: "cancel"
        enabled: root.keysMine && root.searchReturn !== null && !Hotkeys.canCancel
        onActivated: root.endSearch()
    }
    Shortcut { action: "previousSlide"; enabled: root.keysMine
               onActivated: root.searchMode ? root.stepColumn(-1) : root.stepAndPlay(-1) }
    Shortcut { action: "nextSlide"; enabled: root.keysMine
               onActivated: root.searchMode ? root.stepColumn(1) : root.stepAndPlay(1) }
    Shortcut {
        action: "accept"
        enabled: root.keysMine && !Hotkeys.canAccept
        // WHILE A SEARCH IS UP Enter takes the walked result (and leaves the search);
        // otherwise it stages the pick as it always has.
        onActivated: root.searchMode ? root.takeMatch() : root.playPicked()
    }

    // Pushing into a text variable that holds typed words: ask before the words are replaced.
    ConfirmDialog {
        id: replaceWordsConfirm
        property string variableName: ""
        property string words: ""
        title: qsTr("Replace “%1”?").arg(replaceWordsConfirm.variableName)
        message: qsTr("It holds “%1”. Pushing makes it a list of the pushed entries instead — those words are replaced.")
                     .arg(replaceWordsConfirm.words)
        confirmLabel: qsTr("Replace")
        onConfirmed: {
            const pending = root.pendingPush
            root.pendingPush = null
            replaceWordsConfirm.close()
            if (pending)
                root.pushHistory(pending.action, pending.row, true)
        }
        onDismissed: {
            root.pendingPush = null
            replaceWordsConfirm.close()
        }
    }

    // The push menu (a History row's right-click, or the header's Push button): the app's own drop-down.
    MenuCatcher { menu: pushMenu }
    DropdownPanel {
        id: pushMenu
        z: 50
        visible: false
        fitContentWidth: true
        onItemActivated: (label, item) => {
            pushMenu.visible = false
            if (item && item.id !== undefined)
                root.pushHistory(String(item.id), root.pushRow)
        }
    }

    onVisibleChanged: {
        if (!root.visible) {
            templatePicker.open = false
            // The page is opened from THIS pane's preview, and off screen its Play is unreachable: a page
            // left up could not be closed.
            if (root.centerPreviewOpen)
                root.centerPreviewRequested(null)
            // ...and the moment to remember this tab's own split choice (see the
            // re-apply on the way back in, below).
            const p = root.adapter ? String(root.adapter.optionsPrefix || "") : ""
            if (p !== "") {
                root.rememberedSplit = root.options[p + ".splitLongVerses"] === true
                root.hasRememberedSplit = true
            }
            // Leaving the tab is the moment to have the place in the store.
            root.saveReading()
            return
        }
        const p = root.adapter ? String(root.adapter.optionsPrefix || "") : ""
        if (p !== "" && root.hasRememberedSplit
                && (root.options[p + ".splitLongVerses"] === true) !== root.rememberedSplit) {
            SettingsService.setValue(p + ".splitLongVerses", root.rememberedSplit)
        }
        root.refillTriedFor = ""
        root.refillIfStale()
        root.syncCenterPreview()      // the tab's remembered page comes back with the tab
    }
}