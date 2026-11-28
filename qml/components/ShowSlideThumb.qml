import QtQuick
import VGRPresenterUI
import "SlideSplit.js" as SlideSplit

// ONE SHOW SLIDE, SMALL — the shared way a page pictures a show by one of its slides (the Dynamic shows
// grid; any list that shows a show by its first slide). Give it a `path` (and a `slideIndex`, 0 = the
// first slide), or hand it a `slide` directly.
//
// It does the three things every such picture needs, so no page re-does them its own way:
//   * READ OFF THE INTERFACE THREAD — ShowService.peekShow answers "pending" first and the picture fills
//     in when the read lands (peekRevision); an edit saved to the file is read again the same way.
//   * COMPOSED LIKE THE SHOW PAGE AND THE OUTPUTS — LiveOutputService.previewWithActiveStyle, the same
//     call ShowCenter makes for every slide. A slide whose group has no template (a dynamic show) comes
//     out exactly as drawn; its {variable_…} blocks show their current words.
//   * LIVE CONTENT TICKS — a clock or timer block keeps counting.
Rectangle {
    id: root
    objectName: "showSlideThumb"   // (the VGR_THUMB_TEST probe finds the page's thumbnails by it)

    property string path: ""
    property int slideIndex: 0
    property var slide: undefined          // a slide handed in (skips the read)
    // AS DRAWN: the slide is its own design (a dynamic show). The composer otherwise hands every show slide
    // to the output style's Shows template (SlideComposer: unless the slide says `templateOverride`), and
    // a free-placed {variable_…} block has no box there to land in — the thumbnail came out empty.
    property bool asDrawn: false
    property string category: ""           // the show's library category (a style may template it)

    // THE REVISION IS USED, NOT JUST READ. A bare `ShowService.peekRevision` statement is dropped by the
    // QML ahead-of-time compiler when this binding compiles to C++ (its value goes nowhere), and with it
    // the dependency: the binding answered "pending" once and was never asked again — every card on the
    // Functions tab's Dynamic shows page stayed blank. (VGR_THUMB_TEST photographs exactly that page.)
    readonly property var peeked: {
        const revision = ShowService.peekRevision
        return revision >= 0 && root.slide === undefined && root.path !== ""
               ? ShowService.peekShow(root.path) : null
    }
    // The slide as the Show page plays it: an item's own Max lines / Max words split it first (SlideSplit), so
    // the picture is the part that goes on air first — the same answer the Show page gives.
    readonly property var source: {
        if (root.slide !== undefined)
            return root.slide
        const show = root.peeked && root.peeked.ok ? root.peeked.show : null
        const slides = show ? SlideSplit.splitByItems(show.slides ?? [], (text) => MetadataFields.resolveVariables(text),
                                                      (text, style) => TextFormatService.applyList(text, style)) : []
        return slides.length > root.slideIndex ? slides[root.slideIndex] : null
    }
    // The slide as it is drawn.
    readonly property var composed: {
        if (!root.source)
            return null
        const tagged = Object.assign({}, root.source, { showCategory: root.category })
        if (root.asDrawn)
            tagged.templateOverride = true
        return LiveOutputService.previewWithActiveStyle(tagged)
    }
    readonly property bool pending: !!root.peeked && root.peeked.pending === true
    readonly property bool empty: !root.pending && (!root.composed || (root.composed.blocks ?? []).length === 0)

    // A THUMBNAIL THAT DRAWS NOTHING SAYS WHY — once per show, in engine.log (a blank card gave no clue).
    property string reportedEmpty: ""
    onEmptyChanged: root.reportIfEmpty()
    Component.onCompleted: root.reportIfEmpty()   // (a cached read can be empty from the first frame)
    function reportIfEmpty() {
        if (!root.empty || root.path === "" || root.reportedEmpty === root.path)
            return
        root.reportedEmpty = root.path
        const why = root.peeked && !root.peeked.ok ? "the show could not be read: " + String(root.peeked.error ?? "")
                  : !root.source ? "the show has no slide " + (root.slideIndex + 1)
                  : root.composed && root.composed.refusedByStyle === true ? "the active output style does not show this content"
                  : "the slide composed to no blocks (stored blocks: " + ((root.source.blocks ?? []).length) + ")"
        EngineBridge.log("warning", "ShowSlideThumb", "nothing to draw for " + root.path + " — " + why)
    }

    readonly property bool hasLiveContent: !!root.composed
        && (root.composed.blocks ?? []).some((b) => b.kind === "clock" || b.kind === "timer")
    LiveClock { id: ticker; running: root.hasLiveContent }

    height: StageGrid.heightForWidth(width)
    color: "#000"
    clip: true

    DesignPreview {
        width: parent.width
        showBindPlaceholders: false
        blocks: root.composed ? (root.composed.blocks ?? []) : []
        background: root.composed ? (root.composed.background ?? "transparent") : "transparent"
        showCheckerboard: !root.composed || root.composed.frameTransparent === true
        now: ticker.now
    }
}
