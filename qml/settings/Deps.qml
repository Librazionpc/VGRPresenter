pragma Singleton
import QtQuick

// A BINDING THAT DEPENDS ON A VALUE IT DOES NOT OTHERWISE USE — a revision counter bumped when an
// invokable's answer changed (`LiveOutputService.feedHealthRev`, `ShowService.peekRevision`, a pane's
// `modelsRev`). The old idiom was to read it as a statement of its own:
//
//     readonly property bool stalled: {
//         void LiveOutputService.feedHealthRev          // DROPPED when the binding compiles to C++
//         return LiveOutputService.outputFeedStalled(name)
//     }
//
// qmlcachegen compiles such a binding ahead of time and removes the read, because its value goes nowhere
// — and with it the dependency: the binding is computed once and never again (the Dynamic shows
// thumbnails stayed "pending" for the whole run). A CALL cannot be removed, and its arguments must be
// read, so the dependency is kept whether the binding is compiled or interpreted:
//
//         Deps.on(LiveOutputService.feedHealthRev)
//
// tools/check_aot_bare_reads.mjs finds any bare read left in a compiled binding.
QtObject {
    // Takes the values the binding depends on and does nothing with them.
    function on(a, b, c, d) { return true }
}
