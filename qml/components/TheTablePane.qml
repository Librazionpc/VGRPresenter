import QtQuick
import VGRPresenterUI

ReferencePane {
    id: pane

    supportsTemplates: true
    // No "Use default template" here (user call) - The Table's sermon templates aren't scripture-style
    // placeholders with a single built-in fallback the way Scripture's are.
    showUseDefaultTemplateButton: false

    adapter: QtObject {
        id: ad
        // ---- The tab's own left rail ----
        // The Collections list is gone (user call): the pane draws these four sections with
        // the SHARED sidebar rows (LibrarySidebar + SidebarRow, the same component the Shows
        // categories, Media folders and Functions rail use). "Sermons" is the library as it
        // always was; the other three read the reader's own record in the service.
        readonly property var sidebarRows: () => [
            { key: "sermons",   label: qsTr("Sermons"),         icon: "book",  count: TheTableService.sermonCount() },
            { key: "history",   label: qsTr("Speaker Ref"),         icon: "clock", count: TheTableService.recentSermonCount() },
            { key: "searches",  label: qsTr("Search History"), icon: "search", count: TheTableService.searchHistoryCount() },
            { key: "favourite", label: qsTr("Favourite"),       icon: "star",  count: TheTableService.favouriteSermonCount() + TheTableService.favouritePartCount() },
            { key: "highlights", label: qsTr("Highlights"),     icon: "highlighter", count: TheTableService.highlightRows().length },
            { key: "frequent",  label: qsTr("Frequently used"), icon: "zap",   count: TheTableService.frequentSermonCount() }
        ]
        // NO ADD ACTIONS (user call: "remove the add buttons since we are the ones supplying
        // it"). The Table's sermons ship with the app — the scraped source is merged into the
        // same library — so the pane offers no Add/New sermon buttons at all: leaving the
        // adapter without addLabel/importNew is what makes ReferencePane hide the column.
        readonly property string loadingText: qsTr("Opening the library…")
        readonly property string emptyText: qsTr("No sermons in the library.")
        readonly property string searchHint: qsTr("Type words to find in the sermons, then press Enter.")
        // What one picked piece is called here — the empty preview and the centre page word their hint with it.
        readonly property string pickHint: qsTr("Pick a paragraph")
        readonly property string searchPlaceholder: qsTr("Search in the sermons")
        // The Table's options live under the "table." settings prefix (its own
        // sliders — paragraph numbers, splitting, per-slide counts).
        readonly property string optionsPrefix: "table"
        // GO-LIVE identity (same contract as ScripturePane's adapter).
        readonly property string contentType: "table"
        readonly property string tabLabel: qsTr("The Table")
        readonly property string readingKey: "session.tableReading"

        readonly property var sources: () => TheTableService.sources()
        readonly property var loading: () => TheTableService.loading
        // ---- the rail's sections: "Sermons" is the browse pair; the rest are one list ----
        readonly property var browseSections: ["sermons"]
        readonly property var sermons: () => TheTableService.sermons()
        readonly property var sectionRows: (key) => {
            if (key === "history")
                return TheTableService.recentSermons()
            if (key === "searches")
                return TheTableService.searchHistory()
            if (key === "favourite")
                // Starred paragraphs first (each opens its exact piece), then starred sermons.
                return TheTableService.favouriteParts().concat(TheTableService.favouriteSermons())
            if (key === "frequent")
                return TheTableService.frequentSermons()
            if (key === "highlights")
                return TheTableService.highlightRows()
            return []
        }
        readonly property var isPartFavourite: (bookId, chapter, number, partIndex) => TheTableService.isPartFavourite(bookId, chapter, number, partIndex)
        readonly property var setPartFavourite: (bookId, chapter, number, partIndex, words, text, on) => TheTableService.setPartFavourite(bookId, chapter, number, partIndex, words, text, on)
        readonly property var isFavourite: (bookId, chapter) => TheTableService.isSermonFavourite(bookId, chapter)
        readonly property var setFavourite: (bookId, chapter, on) => TheTableService.setSermonFavourite(bookId, chapter, on)
        readonly property var noteUsed: (bookId, chapter) => TheTableService.noteSermonUsed(bookId, chapter)
        // A History row as a list-variable entry (Functions · Variables): the citation plus the paragraphs read.
        readonly property var historyEntry: (bookId, chapter) => TheTableService.historyEntry(bookId, chapter)
        // THE PARAGRAPHS READ in a sermon: the pane reports the pick (sparse "1, 15, 16" or a
        // stretch 23–30 — the service folds it into runs), and the rows below are what a rail
        // row words it with ("1, 15, 16, 23-30").
        readonly property var notePartsRead: (bookId, chapter, numbers) => TheTableService.notePartsRead(bookId, chapter, numbers)
        readonly property var readParts: (bookId, chapter) => TheTableService.readParts(bookId, chapter)
        readonly property var readPartsLabel: (bookId, chapter) => TheTableService.readPartsLabel(bookId, chapter)
        readonly property var readIncludedNumbers: (bookId, chapter) => TheTableService.readIncludedNumbers(bookId, chapter)
        readonly property var isPartRead: (bookId, chapter, number) => TheTableService.isPartRead(bookId, chapter, number)
        readonly property var setPartReadIncluded: (bookId, chapter, number, on) => TheTableService.setPartReadIncluded(bookId, chapter, number, on)
        readonly property var isPartReadIncluded: (bookId, chapter, number) => TheTableService.isPartReadIncluded(bookId, chapter, number)
        // The Table's template hooks: its own setting key and its own
        // "table"-type layouts in the SHARED template library.
        readonly property var templateId: () => TheTableService.templateId()
        readonly property var defaultTemplateId: () => TheTableService.defaultTemplateId()
        readonly property var templateName: (id) => TheTableService.templateName(id)
        readonly property var templates: () => TheTableService.templates()
        readonly property var setTemplate: (id) => TheTableService.setTemplate(id)
        readonly property var books: (id) => TheTableService.books(id)
        readonly property var chapter: (src, bookId, n) => TheTableService.chapter(bookId, n)
        readonly property var chapterAsync: (src, bookId, n, token) => TheTableService.chapterAsync(bookId, n, token)
        readonly property var chapterPeekAsync: (src, bookId, n, token) => TheTableService.previewChapterAsync(bookId, n, token)
        readonly property var reference: (book, ch, nums) => TheTableService.reference(book, ch, nums)
        readonly property var resolve: (text, srcId) => TheTableService.resolve(text)
        readonly property bool supportsChapterLock: true
        readonly property var search: (text, srcId, exact, bookId, chapter) => TheTableService.search(text, 120, exact, false, bookId, chapter)
        // ASYNC pill search: the pane prefers this when present (token-guarded,
        // answers via TheTableService.searchResultsReady -> the pane's Connections).
        readonly property var searchAsync: (text, srcId, token, exact, bookId, chapter) => TheTableService.searchAsync(text, 120, token, exact, bookId, chapter)
        readonly property var preview: (src, bookId, ch, nums) => TheTableService.preview(bookId, ch, nums)
        // The picked paragraphs as show slides, template-split by the tab's options.
        readonly property var slides: (src, bookId, ch, nums) => TheTableService.slides(bookId, ch, nums)
        // One group of slides per paragraph, from ONE read of the sermon (the rail builds a show from the reads).
        readonly property var slidesEach: (src, bookId, ch, nums) => TheTableService.slidesEach(bookId, ch, nums)
        readonly property var goLive: (name, slides) => LiveOutputService.stageSlides(name, slides, QStringLiteral("table"))
        readonly property var liveIsOurs: (refText) => LiveOutputService.live
                                             && refText !== "" && LiveOutputService.onAirTitle === refText
        readonly property var stagedIsOurs: (refText) => LiveOutputService.stagedIsOurs(refText)
        readonly property var importing: () => TheTableService.importing
        readonly property var progress: () => TheTableService.progress
        // ---- User data (notes & highlights, persisted in the library JSON) ----
        readonly property var chapterUserData: (src, bookId, ch) => TheTableService.chapterUserData(bookId, ch)
        readonly property var setNote: (src, reference, text) => TheTableService.setNote(reference, text)
        readonly property var setHighlighted: (src, reference, on) => TheTableService.setHighlighted(reference, on)
        readonly property var notes: (src) => TheTableService.notes()
        readonly property var userData: ({
            chapterUserData: ad.chapterUserData,
            setNote: ad.setNote,
            setHighlighted: ad.setHighlighted,
            notes: ad.notes,
            noteSearch: (words, paused) => TheTableService.noteSearch(words, paused === true),
            removeSearch: (key) => TheTableService.removeSearch(key)
        })
        signal changed()
        signal searchCached(string text)
        property int userDataRevision: 0
        // A go-live's own changes (the service's usesChanged / readsChanged): only what they move re-reads.
        property int useRevision: 0      // History / Frequently used order
        property int railRevision: 0     // the rail's counts (a sermon used for the first time)
        property int readRevision: 0     // History's read labels and switches
    }

    // Service -> adapter: the pane's own Connections re-syncs it.
    Connections {
        target: TheTableService
        function onChanged() { pane.adapter.changed() }
        function onUserDataChanged() { pane.adapter.userDataRevision++ }
        function onUsesChanged(newEntry) {
            pane.adapter.useRevision++
            if (newEntry)
                pane.adapter.railRevision++
        }
        function onReadsChanged() { pane.adapter.readRevision++ }
        // The async pill search's answer (searchAsync's token guard lives in
        // the pane — applySearchResults drops stale tokens).
        function onSearchResultsReady(token, rows) { pane.applySearchResults(token, rows) }
    }

    // GO LIVE: pane -> adapter -> live service (same path Scripture uses).
    onGoLiveRequested: (name, slides) => pane.adapter.goLive(name, slides)
}