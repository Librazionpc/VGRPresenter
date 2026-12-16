import QtQuick
import QtQuick.Dialogs

// QT'S OWN DRAWN DIALOGS — the fallback when the system has no native one (a Linux desktop with no portal,
// GTK or KDE theme). The same on every OS: Qt Quick Dialogs draws them itself (DontUseNativeDialog on the
// file and folder dialogs; MessageDialog has no such option and draws its own when the system has none), so
// nothing has to be installed. QtDialogs asks the system first and only comes here when it has nothing
// (qml/services/DrawnDialogs.cpp makes one of these per call and waits for `finished`).
//
// A window of its own holds the dialog, so it also works before the main window exists.
Window {
    id: host

    // Set by DrawnDialogs before start().
    property string kind: "open"          // open | save | folder | message | question
    property string heading: ""
    property string text: ""
    property var nameFilters: []
    property url startFolder
    property url suggestedFile

    // Read by DrawnDialogs once `finished` fires.
    property bool accepted: false
    property string path: ""
    property bool done: false
    signal finished()

    readonly property bool isMessage: kind === "message" || kind === "question"

    title: heading
    width: isMessage ? 480 : 900
    height: isMessage ? 240 : 620
    minimumWidth: isMessage ? 360 : 640
    minimumHeight: isMessage ? 180 : 420
    flags: Qt.Dialog
    modality: Qt.ApplicationModal
    color: palette.window

    function finish(ok, picked) {
        if (done) return
        done = true
        accepted = ok
        path = picked
        host.close()
        host.finished()
    }

    function start() {
        host.show()
        host.raise()
        host.requestActivate()
        if (kind === "folder") folderDialog.open()
        else if (isMessage) messageDialog.open()
        else fileDialog.open()
    }

    onClosing: finish(false, "")

    FileDialog {
        id: fileDialog
        parentWindow: host
        options: FileDialog.DontUseNativeDialog
        title: host.heading
        fileMode: host.kind === "save" ? FileDialog.SaveFile : FileDialog.OpenFile
        nameFilters: host.nameFilters.length > 0 ? host.nameFilters : [qsTr("All files (*)")]
        currentFolder: host.startFolder
        selectedFile: host.suggestedFile
        onAccepted: host.finish(true, selectedFile.toString())
        onRejected: host.finish(false, "")
    }

    FolderDialog {
        id: folderDialog
        parentWindow: host
        options: FolderDialog.DontUseNativeDialog
        title: host.heading
        currentFolder: host.startFolder
        onAccepted: host.finish(true, selectedFolder.toString())
        onRejected: host.finish(false, "")
    }

    MessageDialog {
        id: messageDialog
        parentWindow: host
        title: host.heading
        text: host.text
        buttons: host.kind === "question" ? (MessageDialog.Yes | MessageDialog.No) : MessageDialog.Ok
        onAccepted: host.finish(true, "")
        onRejected: host.finish(false, "")
    }
}
