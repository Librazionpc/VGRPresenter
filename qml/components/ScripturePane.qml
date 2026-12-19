import QtQuick
import VGRPresenterUI

ReferencePane {
    id: pane

    supportsTemplates: true

    adapter: QtObject {
        id: ad
        // ---- The tab's own rail (same shared rows as The Table) -------------------
        // Collections is this tab's BROWSE section: the books + chapters pair stays, and
        // the Bibles list stays under the rail (see sourceListWithRail) because the
        // version is how a collection is read, not a section of its own. History,
        // Favourite and Frequently used read this tab's OWN record — a separate store
        // from The Table's (`scripture_reader.json`).
        readonly property var browseSections: ["collections"]
        readonly property bool sourceListWithRail: true
        readonly property var sidebarRows: () => [
            { key: "collections", label: qsTr("Collections"),     icon: "bible", count: ScriptureService.bibles.length },
            { key: "history",     label: qsTr("Speaker Ref"),         icon: "clock", count: ScriptureService.recentChapterCount(pane.sourceId) },
            { key: "searches",  label: qsTr("Search History"), icon: "search", count: ScriptureService.searchHistoryCount() },
            { key: "favourite",   label: qsTr("Favourite"),       icon: "star",  count: ScriptureService.favouriteChapterCount(pane.sourceId) },
            { key: "highlights",  label: qsTr("Highlights"),      icon: "highlighter", count: ScriptureService.highlightRows(pane.sourceId).length },
            { key: "frequent",   label: qsTr("Frequently used"), icon: "zap",   count: ScriptureService.frequentChapterCount(pane.sourceId) }
        ]
        readonly property var sectionRows: (key) => {
            if (key === "history")
                return ScriptureService.recentChapters(pane.sourceId)
            if (key === "searches")
                return ScriptureService.searchHistory()
            if (key === "favourite")
                return ScriptureService.favouriteChapters(pane.sourceId)
            if (key === "frequent")
                return ScriptureService.frequentChapters(pane.sourceId)
            if (key === "highlights")
                return ScriptureService.highlightRows(pane.sourceId)
            return []
        }
        function sectionEmptyText(key) {
            if (key === "searches")
                return qsTr("No searches yet — what you search for in this tab lands here.")
            if (key === "history")
                return qsTr("No chapters opened yet — a chapter you open or put on air lands here.")
            if (key === "favourite")
                return qsTr("No favourite chapters yet — star a chapter with the ☆ beside its name.")
            if (key === "frequent")
                return qsTr("Nothing used yet — the chapters you use most gather here.")
            if (key === "highlights")
                return qsTr("No highlights yet — drag across some words on the preview, then press Highlight.")
            return ""
        }
        readonly property var isFavourite: (bookId, chapter) => ScriptureService.isChapterFavourite(String(bookId), Number(chapter))
        readonly property var setFavourite: (bookId, chapter, on) => ScriptureService.setChapterFavourite(String(bookId), Number(chapter), on)
        readonly property var noteUsed: (bookId, chapter) => ScriptureService.noteChapterUsed(String(bookId), Number(chapter))
        // THE VERSES THAT WENT ON AIR — the same contract as The Table's paragraphs (ReadLog.h), so
        // History lists them, switches them and pushes them alike.
        readonly property var notePartsRead: (bookId, chapter, numbers) => ScriptureService.notePartsRead(String(bookId), Number(chapter), numbers)
        readonly property var readParts: (bookId, chapter) => ScriptureService.readParts(String(bookId), Number(chapter))
        readonly property var readPartsLabel: (bookId, chapter) => ScriptureService.readPartsLabel(String(bookId), Number(chapter))
        readonly property var isPartRead: (bookId, chapter, number) => ScriptureService.isPartRead(String(bookId), Number(chapter), Number(number))
        readonly property var readIncludedNumbers: (bookId, chapter) => ScriptureService.readIncludedNumbers(String(bookId), Number(chapter))
        readonly property var setPartReadIncluded: (bookId, chapter, number, on) => ScriptureService.setPartReadIncluded(String(bookId), Number(chapter), Number(number), on)
        readonly property var isPartReadIncluded: (bookId, chapter, number) => ScriptureService.isPartReadIncluded(String(bookId), Number(chapter), Number(number))
        // A History row as a list-variable entry (Functions · Variables): the chapter's citation.
        readonly property var historyEntry: (bookId, chapter) => ScriptureService.historyEntry(pane.sourceId, String(bookId), Number(chapter))
        // The tab's wording (the shared pane is fully generic).
        readonly property string sidebarLabel: qsTr("Bibles")
        readonly property string addLabel: qsTr("New scripture")
        readonly property string loadingText: qsTr("Reading the Bibles…")
        readonly property string emptyText: qsTr("No Bible is installed yet.")
        readonly property string searchHint: qsTr("Type words to find in this Bible, then press Enter.")
        // What one picked piece is called here — the empty preview and the centre page word their hint with it.
        readonly property string pickHint: qsTr("Pick a verse")
        readonly property string searchPlaceholder: qsTr("Search in this Bible")
        // Scripture's options live under the "scripture." settings prefix.
        readonly property string optionsPrefix: "scripture"
        // GO-LIVE identity: the content kind this tab produces (checked against
        // the active output's style pills) and its display name for toasts.
        readonly property string contentType: "scripture"
        readonly property string tabLabel: qsTr("Scripture")
        readonly property string sessionSourceKey: "session.scriptureBible"
        // WHERE THE READER WAS: the open Bible, book, chapter, picked verses and the
        // row at the top of the list, as one JSON value (ReferencePane's readingKey).
        readonly property string readingKey: "session.scriptureReading"
        readonly property var setTemplate: (id) => {
            if (TemplateLibraryService.accept(id, "scripture"))
                SettingsService.setValue("scripture.template", id)
        }

        readonly property var sources: () => ScriptureService.bibles
        readonly property var loading: () => ScriptureService.loading
        readonly property var books: (id) => ScriptureService.books(id)
        readonly property var chapter: (src, bookId, n) => ScriptureService.chapter(src, bookId, n)
        readonly property var chapterAsync: (src, bookId, n, token) => ScriptureService.chapterAsync(src, bookId, n, token)
        readonly property var reference: (book, ch, nums) => ScriptureService.reference(book, ch, nums)
        readonly property var resolve: (text, srcId) => ScriptureService.resolve(text, srcId)
        readonly property bool supportsChapterLock: true
        readonly property var search: (text, srcId, exact, bookId, chapter) => ScriptureService.search(text, srcId, 60, exact, bookId, chapter)
        // ASYNC pill search: the pane prefers this when present (token-guarded,
        // answers via ScriptureService.searchResultsReady -> the pane's Connections).
        readonly property var searchAsync: (text, srcId, token, exact, bookId, chapter) => ScriptureService.searchAsync(text, srcId, 60, token, exact, bookId, chapter)
        readonly property var preview: (src, bookId, ch, nums) => ScriptureService.preview(src, bookId, ch, nums)
        readonly property var slides: (src, bookId, ch, nums) => ScriptureService.slides(src, bookId, ch, nums)
        // One group of slides per verse, from ONE read of the chapter (the rail builds a show from the reads).
        readonly property var slidesEach: (src, bookId, ch, nums) => ScriptureService.slidesEach(src, bookId, ch, nums)
        readonly property var goLive: (name, slides) => LiveOutputService.stageSlides(name, slides, QStringLiteral("scripture"))
        readonly property var liveIsOurs: (refText) => LiveOutputService.live
                                             && refText !== "" && LiveOutputService.onAirTitle === refText
        readonly property var stagedIsOurs: (refText) => LiveOutputService.stagedIsOurs(refText)
        readonly property var importNew: () => ScriptureService.importBible()
        // No bulk folder action on Scripture — Bibles install one JSON at a time.
        readonly property string addFolderLabel: ""
        readonly property var importFolder: null
        readonly property var importing: () => SearchService.bibleImporting
        readonly property var progress: () => SearchService.bibleProgress
        readonly property var templateId: () => ScriptureService.templateId()
        readonly property var templateName: (id) => ScriptureService.templateName(id)
        readonly property var defaultTemplateId: () => ScriptureService.defaultTemplateId()
        readonly property var templates: () => ScriptureService.templates()
        // ---- User data (notes & highlights, the engine's §User Data store) ----
        readonly property var chapterUserData: (src, bookId, ch) => ScriptureService.chapterUserData(src, bookId, ch)
        readonly property var setNote: (src, reference, text) => ScriptureService.setNote(src, reference, text)
        readonly property var setHighlighted: (src, reference, on) => ScriptureService.setHighlighted(src, reference, on)
        readonly property var notes: (src) => ScriptureService.notes(src)
        readonly property var userData: ({
            chapterUserData: ad.chapterUserData,
            setNote: ad.setNote,
            setHighlighted: ad.setHighlighted,
            notes: ad.notes,
            noteSearch: (words, paused) => ScriptureService.noteSearch(words, paused === true),
            removeSearch: (key) => ScriptureService.removeSearch(key)
        })
        signal changed()
        signal searchCached(string text)
        property int userDataRevision: 0
        // A go-live's own changes (the service's usesChanged / readsChanged): only what they move re-reads.
        property int useRevision: 0      // History / Frequently used order
        property int railRevision: 0     // the rail's counts (a chapter used for the first time)
        property int readRevision: 0     // History's read labels and switches
    }

    // Service -> adapter: the pane's own Connections re-syncs it.
    Connections {
        target: ScriptureService
        function onChanged() { pane.adapter.changed() }
        function onUserDataChanged() { pane.adapter.userDataRevision++ }
        // The reader's record landed, or a chapter was starred / used: the rail's lists
        // and badges re-read (no setting is written for these).
        function onReaderChanged() { pane.adapter.userDataRevision++ }
        function onUsesChanged(newEntry) {
            pane.adapter.useRevision++
            if (newEntry)
                pane.adapter.railRevision++
        }
        function onReadsChanged() { pane.adapter.readRevision++ }
        // The async pill search's answer (searchAsync's token guard lives in
        // the pane — applySearchResults drops stale tokens).
        function onSearchResultsReady(token, rows) { pane.applySearchResults(token, rows) }
        function onChapterCached(bibleId, bookId, chapter) { pane.corpusCacheLanded() }
        function onReferenceCached(bibleId, text) { pane.corpusCacheLanded() }
        // The sync search()'s worker answer (the pane's fallback path re-asks on it).
        function onSearchCached(text) { pane.adapter.searchCached(text) }
    }

    // GO LIVE: pane -> adapter -> live service.
    onGoLiveRequested: (name, slides) => pane.adapter.goLive(name, slides)
}