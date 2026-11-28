import QtQuick

// "SOMETHING IN THIS LIST CHANGED" — the one way a page hears it. Pages used to spell out a Connections with
// onDataChanged / onRowsInserted / onRowsRemoved / onModelReset by hand (33 copies), and the copies drifted: some
// had no onModelReset, so a reset of the list (a roster reload) never reached them.
//
//   ModelWatch { model: OutputListModel; onTouched: root.modelsRev++ }        // any change, data included
//   ModelWatch { model: BusListModel; onRowsMoved: picks.clear() }            // rows in / out / reset only
QtObject {
    id: root
    property var model: null
    signal touched()      // any change: a row's data, a row in or out, a reset
    signal rowsMoved()    // the rows themselves: in, out, or a reset

    property Connections _watch: Connections {
        target: root.model
        ignoreUnknownSignals: true
        function onDataChanged() { root.touched() }
        function onRowsInserted() { root.rowsMoved(); root.touched() }
        function onRowsRemoved() { root.rowsMoved(); root.touched() }
        function onModelReset() { root.rowsMoved(); root.touched() }
    }
}
