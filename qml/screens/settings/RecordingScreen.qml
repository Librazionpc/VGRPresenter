import QtQuick
import VGRPresenterUI
import "../../components"

Item {
    id: root
    objectName: "selfTestRecordingScreen"

    // Bumped on any change to either model so the usage counts and the empty
    // state recompute (plain Q_INVOKABLE reads in bindings are not tracked).
    property int modelsRev: 0
    ModelWatch { model: OutputListModel; onTouched: root.modelsRev++ }
    ModelWatch { model: PresetListModel; onTouched: root.modelsRev++ }

    readonly property var kinds: [
        { key: "recording", label: qsTr("Recording") },
        { key: "audio", label: qsTr("Audio") },
        { key: "streaming", label: qsTr("Streaming") }
    ]
    function kindLabel(key) { return key === "streaming" ? qsTr("Streaming") : key === "audio" ? qsTr("Audio") : qsTr("Recording") }
    // One colour and glyph per kind, on the page and in the popup: a recording is red, a stream is the accent,
    // audio is the audio wire's purple.
    function kindTint(key) { return key === "streaming" ? Theme.accentLight : key === "audio" ? Theme.wireAudio : Theme.dangerLight }
    function kindGlyph(key) { return key === "streaming" ? "activity" : key === "audio" ? "volume2" : "fileText" }
    function kindNote(key) { return key === "streaming" ? qsTr("Send it live") : key === "audio" ? qsTr("Sound only") : qsTr("Picture and sound") }

    readonly property var platforms: [
        { key: "youtube", label: qsTr("YouTube"), url: "rtmp://a.rtmp.youtube.com/live2" },
        { key: "twitch", label: qsTr("Twitch"), url: "rtmp://live.twitch.tv/app" },
        { key: "facebook", label: qsTr("Facebook"), url: "rtmps://live-api-s.facebook.com:443/rtmp/" },
        { key: "rtmp", label: qsTr("Custom RTMP"), url: "" }
    ]
    readonly property var containers: ["MKV", "MP4"]
    readonly property var frameRates: ["24 fps", "30 fps", "50 fps", "60 fps"]
    readonly property var resolutions: ["720p", "1080p", "4K"]

    function containerOk(name, kind) {
        const list = RecordingService.availableContainers
        if (kind === "audio" && EngineBridge.platformCapabilities.audioRecording === false)
            return false
        if (kind === "recording" && EngineBridge.platformCapabilities.videoRecording === false)
            return false
        return list.length === 0 || list.indexOf(String(name).toUpperCase()) >= 0
    }
    // The warning for a saved choice the engine cannot honour ("" = fine).
    function unavailableNote(kind) {
        const chosen = root.cfgText(kind === "audio" ? "format" : "container")
        if (root.containerOk(chosen, kind))
            return ""
        return qsTr("This build can't use %1 yet — a take with it is refused when it starts. Pick one of the available choices.")
               .arg(chosen)
    }
    // What the chosen file type costs on this machine ("" = nothing to say).
    function containerNote() {
        const container = root.cfgText("container")
        if (RecordingService.containersWithoutH264.indexOf(container) < 0)
            return ""
        return qsTr("On this computer an %1 file can't hold H.264 video, so the picture is saved in an older video format. Choose MP4 if you want H.264.")
               .arg(container)
    }

    // How many outputs on Settings · Routing use the preset.
    function usage(presetId) {
        Deps.on(root.modelsRev)
        return PresetListModel.usageCount(presetId)
    }

    // ---- Right-click menu (Edit / Duplicate / Delete) --------------------
    // The same drop-down Styles uses, so a row keeps its whole width.
    property int contextRow: -1
    property string contextId: ""
    property string contextName: ""
    MenuCatcher {
        menu: presetContextMenu
    }
    DropdownPanel {
        id: presetContextMenu
        z: 50
        visible: false
        model: [
            { label: qsTr("Edit") },
            { label: qsTr("Duplicate") },
            { divider: true },
            { label: qsTr("Delete"), danger: true }
        ]
        onItemActivated: (label) => {
            presetContextMenu.visible = false
            if (root.contextRow < 0)
                return
            if (label === qsTr("Edit"))
                root.openEdit(root.contextRow)
            else if (label === qsTr("Duplicate"))
                PresetListModel.duplicatePreset(root.contextRow)
            else if (label === qsTr("Delete"))
                root.requestDelete(root.contextRow, root.contextId, root.contextName)
        }
    }

    // ---- Delete: straight away when nothing uses it, else after asking ----
    property int deleteRow: -1
    property string deleteName: ""
    property int deleteUsers: 0
    function requestDelete(row, presetId, name) {
        const users = PresetListModel.usageCount(presetId)
        if (users === 0) {
            PresetListModel.removePreset(row)
            return
        }
        root.deleteRow = row
        root.deleteName = name
        root.deleteUsers = users
        deleteConfirm.open()
    }
    ConfirmDialog {
        id: deleteConfirm
        title: qsTr("Delete “%1”?").arg(root.deleteName)
        message: root.deleteUsers === 1
                 ? qsTr("1 output on Routing uses this preset. It stays on the canvas with no preset, and will not record or stream until you pick another.")
                 : qsTr("%1 outputs on Routing use this preset. They stay on the canvas with no preset, and will not record or stream until you pick another.").arg(root.deleteUsers)
        confirmLabel: qsTr("Delete")
        onConfirmed: {
            if (root.deleteRow >= 0)
                PresetListModel.removePreset(root.deleteRow)
            root.deleteRow = -1
            deleteConfirm.close()
        }
        onDismissed: {
            root.deleteRow = -1
            deleteConfirm.close()
        }
    }

    // ---- Add / Edit dialog -------------------------------------------------
    // Buffered copies, loaded when the dialog opens — the model is only written
    // on Save (every dialog's Cancel/Save contract). `dlgRow` < 0 = adding.
    property bool dlgShown: false
    property int dlgRow: -1
    readonly property string dlgPresetId: root.dlgRow < 0 ? "" : String(PresetListModel.getPreset(root.dlgRow).id ?? "")
    readonly property bool dlgIsAdd: root.dlgRow < 0
    property string dlgKind: "recording"
    property string dlgName: ""
    property var dlgCfg: ({})

    function setCfg(key, value) {
        root.clearError(key)
        const next = Object.assign({}, root.dlgCfg)
        next[key] = value
        root.dlgCfg = next
    }
    function cfgText(key) {
        const v = root.dlgCfg[key]
        return v === undefined || v === null ? "" : String(v)
    }

    // THE OUTPUT FOLDER IS REMEMBERED: a new preset starts with the folder last saved in one (video and sound
    // each their own), so it is not filled in again every time.
    property string dlgFolderAtOpen: ""
    function lastFolder(kind) {
        const v = kind === "audio" ? SettingsService.values["session.recordingLastAudioFolder"]
                                   : SettingsService.values["session.recordingLastVideoFolder"]
        return String(v ?? "")
    }
    function rememberFolder(kind, folder) {
        if (kind === "streaming" || folder === root.lastFolder(kind))
            return
        if (kind === "audio")
            SettingsService.setValue("session.recordingLastAudioFolder", folder)
        else
            SettingsService.setValue("session.recordingLastVideoFolder", folder)
    }
    // YouTube: the account (recommended) or a pasted stream key. The engine says which a preset is.
    readonly property bool dlgUsesAccount: PresetListModel.usesAccount(root.dlgCfg)
    function withConnect(kind, cfg) {
        if (kind === "streaming" && !cfg.connect)
            cfg.connect = String(cfg.streamKey ?? "").trim() !== "" ? "key" : "account"
        return cfg
    }
    function newPresetConfig(kind) {
        const cfg = PresetListModel.defaultConfig(kind)
        if (kind !== "streaming")
            cfg.outputFolder = root.lastFolder(kind)
        return root.withConnect(kind, cfg)
    }

    // Adding starts on Recording; the type chips can switch it before Add.
    function openAdd(kind) {
        root.dlgErrors = ({})
        root.dlgRow = -1
        root.dlgKind = kind === "streaming" ? "streaming" : kind === "audio" ? "audio" : "recording"
        root.dlgName = ""
        root.dlgCfg = root.newPresetConfig(root.dlgKind)
        root.dlgFolderAtOpen = root.cfgText("outputFolder")
        root.dlgShown = true
    }
    function openEdit(row) {
        root.dlgErrors = ({})
        const p = PresetListModel.getPreset(row)
        if (p.id === undefined)
            return
        root.dlgRow = row
        root.dlgKind = p.kind
        root.dlgName = p.name
        root.dlgCfg = root.withConnect(p.kind, Object.assign({}, p.config))
        root.dlgFolderAtOpen = root.cfgText("outputFolder")
        root.dlgShown = true
    }
    // Switching type while adding swaps in that type's own fields (a stream key
    // has no place on a recording). The name typed so far stays.
    function pickKind(kind) {
        if (!root.dlgIsAdd || root.dlgKind === kind)
            return
        root.dlgKind = kind
        root.dlgCfg = root.newPresetConfig(kind)
        root.dlgFolderAtOpen = root.cfgText("outputFolder")
        root.dlgErrors = ({})
    }
    function pickPlatform(plat) {
        root.setCfg("platform", plat.key)
        // A named platform has a well-known ingest; Custom RTMP keeps whatever is typed.
        if (plat.url !== "")
            root.setCfg("serverUrl", plat.url)
    }
    property var dlgErrors: ({})
    function errorOf(key) { return root.dlgErrors[key] ?? "" }
    function clearError(key) {
        if (root.dlgErrors[key] === undefined)
            return
        const next = Object.assign({}, root.dlgErrors)
        delete next[key]
        root.dlgErrors = next
    }
    function saveDialog() {
        const cfg = Object.assign({}, root.dlgCfg)
        const errors = Object.assign({}, PresetListModel.fieldErrors(root.dlgKind, cfg))
        const nameWhy = PresetListModel.validateName(root.dlgName, root.dlgRow)
        if (nameWhy !== "")
            errors.name = nameWhy
        if (Object.keys(errors).length > 0) {
            root.dlgErrors = errors
            return
        }
        root.dlgErrors = ({})
        const ok = root.dlgIsAdd
            ? PresetListModel.addPreset(root.dlgKind, root.dlgName, cfg)
            : PresetListModel.updatePreset(root.dlgRow, root.dlgName, cfg)
        // A refusal has already toasted its reason (name taken, bad URL, ...) —
        // the dialog stays open so nothing typed is lost.
        if (!ok)
            return
        // Remembered for the next new preset. Emptying a folder that was there forgets it; saving a preset that
        // never had one leaves the memory alone.
        const folder = String(cfg.outputFolder ?? "").trim()
        if (folder !== "" || root.dlgFolderAtOpen !== "")
            root.rememberFolder(root.dlgKind, folder)
        root.dlgShown = false
    }
    function pickFolder() {
        Qt.callLater(root.applyPickedFolder)
    }
    function applyPickedFolder() {
        const path = RecordingService.pickFolder(qsTr("Choose where recordings are saved"))
        if (path !== "")
            root.setCfg("outputFolder", path)
    }

    // ---- Where takes are saved (a preset that names its own folder still wins) ----
    property bool pickingSoundFolder: false
    function chooseRecordingFolder(sound) {
        root.pickingSoundFolder = sound
        Qt.callLater(root.applyRecordingFolder)
    }
    function applyRecordingFolder() {
        const path = RecordingService.pickFolder(root.pickingSoundFolder ? qsTr("Choose where sound recordings are saved")
                                                                         : qsTr("Choose where video recordings are saved"))
        if (path !== "")
            root.setRecordingFolder(root.pickingSoundFolder, path)
    }
    // "" = back to the app's own folder. New presets follow the choice made here, so a folder remembered from an
    // earlier preset is let go.
    function setRecordingFolder(sound, path) {
        if (sound)
            SettingsService.setValue("recording.audioFolder", path)
        else
            SettingsService.setValue("recording.videoFolder", path)
        root.rememberFolder(sound ? "audio" : "recording", "")
    }

    // One folder takes are saved in: what it is for, where it is, and the button that changes it.
    component FolderCard: Rectangle {
        id: folderCard
        property string label: ""
        property string path: ""
        property bool chosen: false
        property color tint: Theme.accentLight
        signal choose()
        signal useOwn()
        height: folderBody.height + 32
        radius: Theme.radiusLg
        color: Theme.card
        border.width: 1
        border.color: Theme.borderSubtle

        Column {
            id: folderBody
            x: 16
            y: 16
            width: parent.width - 32
            spacing: 12

            Item {
                width: parent.width
                height: folderGlyph.height
                GlyphTile {
                    id: folderGlyph
                    glyph: "folder"
                    tint: folderCard.tint
                }
                Column {
                    anchors.left: folderGlyph.right
                    anchors.leftMargin: 12
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 3
                    Text {
                        width: parent.width
                        text: folderCard.label
                        elide: Text.ElideRight
                        color: Theme.textPrimary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                        font.weight: Font.DemiBold
                    }
                    Text {
                        width: parent.width
                        text: folderCard.chosen ? qsTr("Your own folder") : qsTr("The app's folder")
                        elide: Text.ElideRight
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textXs
                    }
                }
            }

            // The path in a field of its own, so a long one reads as a place and not as a sentence.
            Rectangle {
                width: parent.width
                height: 30
                radius: Theme.radiusSm
                color: Theme.surface
                border.width: 1
                border.color: Theme.borderSubtle
                Text {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    verticalAlignment: Text.AlignVCenter
                    text: folderCard.path
                    elide: Text.ElideMiddle
                    color: Theme.textSecondary
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textXs
                }
            }

            Row {
                spacing: Theme.space2
                AppButton {
                    variant: "secondary"
                    text: qsTr("Choose folder…")
                    onClicked: folderCard.choose()
                }
                AppButton {
                    visible: folderCard.chosen
                    variant: "ghost"
                    text: qsTr("Use the app's folder")
                    onClicked: folderCard.useOwn()
                }
            }
        }
    }

    // ---- The list ------------------------------------------------------------
    Flickable {
        id: flick
        anchors.fill: parent
        anchors.rightMargin: Theme.space6 + Theme.space2
        contentWidth: width
        contentHeight: layout.y + layout.height + Theme.space6   // the column's own top offset counts, or the last card sits on the window edge
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: layout
            x: Theme.space6
            // Below the pinned title / Add-preset header (same as Styles).
            y: root.headerHeight
            width: flick.width - Theme.space6
            spacing: 12

            SectionLabel { text: qsTr("Where recordings are saved") }

            // Side by side when there is room, one under the other when there is not.
            Grid {
                id: folderGrid
                objectName: "selfTestRecordingFolders"
                width: parent.width
                columns: width >= 620 ? 2 : 1
                spacing: 12
                readonly property real cardWidth: (width - spacing * (columns - 1)) / columns

                FolderCard {
                    width: folderGrid.cardWidth
                    label: qsTr("Video recordings")
                    tint: Theme.dangerLight
                    path: RecordingService.defaultFolder
                    chosen: String(SettingsService.values["recording.videoFolder"] ?? "") !== ""
                    onChoose: root.chooseRecordingFolder(false)
                    onUseOwn: root.setRecordingFolder(false, "")
                }
                FolderCard {
                    width: folderGrid.cardWidth
                    label: qsTr("Sound recordings")
                    tint: Theme.wireAudio
                    path: RecordingService.defaultAudioFolder
                    chosen: String(SettingsService.values["recording.audioFolder"] ?? "") !== ""
                    onChoose: root.chooseRecordingFolder(true)
                    onUseOwn: root.setRecordingFolder(true, "")
                }
            }

            Item { width: 1; height: 8 }
            SectionLabel {
                text: presetRepeater.count > 0 ? qsTr("Presets  ·  %1").arg(presetRepeater.count) : qsTr("Presets")
            }

            Column {
                id: presetsCol
                width: parent.width
                spacing: 10

                // Empty state — the roster starts empty, nothing is hardcoded.
                Rectangle {
                    // The Repeater's own count — a tracked property, unlike a
                    // rowCount() call, so adding the first preset hides this at once.
                    visible: presetRepeater.count === 0
                    width: parent.width
                    height: emptyText.height + 40
                    radius: Theme.radiusLg
                    color: Theme.card
                    border.width: 1
                    border.color: Theme.borderSubtle
                    Text {
                        id: emptyText
                        x: 20
                        y: 20
                        width: parent.width - 40
                        text: qsTr("No presets yet. Add a Recording preset (where video recording is supported), an Audio preset (using a format available on this machine) or a Streaming preset (an RTMP target), then add it as an output in Settings · Routing.")
                        wrapMode: Text.WordWrap
                        horizontalAlignment: Text.AlignHCenter
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.textSm
                    }
                }

                Repeater {
                    id: presetRepeater
                    model: PresetListModel

                    delegate: Rectangle {
                        id: presetRow
                        required property int index
                        required property string presetId
                        required property string name
                        required property string kind
                        required property string summary

                        readonly property color tint: root.kindTint(presetRow.kind)
                        readonly property int users: root.usage(presetRow.presetId)

                        width: presetsCol.width
                        height: 74
                        radius: Theme.radiusLg
                        color: rowHover.hovered ? Theme.hoverBg : Theme.card
                        border.width: 1
                        border.color: rowHover.hovered ? Qt.alpha(presetRow.tint, 0.45) : Theme.borderSubtle

                        function openMenu(from, x, y) {
                            root.contextRow = presetRow.index
                            root.contextId = presetRow.presetId
                            root.contextName = presetRow.name
                            presetContextMenu.openAt(from, x, y, root)
                        }

                        HoverHandler { id: rowHover }
                        SelectableRow {
                            selection: presetPicks
                            key: presetRow.presetId
                            orderedKeys: () => root.presetKeys()
                            radius: Theme.radiusLg
                        }

                        // Double-click = Edit; right-click = the menu. Declared before the
                        // "more" button so that button's own clicks stay its own.
                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onDoubleClicked: (mouse) => {
                                if (mouse.button === Qt.LeftButton)
                                    root.openEdit(presetRow.index)
                            }
                            onClicked: (mouse) => {
                                if (mouse.button === Qt.RightButton)
                                    presetRow.openMenu(presetRow, mouse.x, mouse.y)
                            }
                        }

                        // The kind's own glyph — the same pair Routing's Outputs
                        // column uses for a recording and a streaming card.
                        GlyphTile {
                            id: tile
                            x: 16
                            anchors.verticalCenter: parent.verticalCenter
                            glyph: root.kindGlyph(presetRow.kind)
                            tint: presetRow.tint
                        }

                        Column {
                            anchors.left: tile.right
                            anchors.leftMargin: 14
                            anchors.right: usagePill.left
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8
                            clip: true

                            Row {
                                spacing: 8

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, Math.max(0, parent.parent.width - kindTag.width - 8))
                                    text: presetRow.name
                                    elide: Text.ElideRight
                                    color: Theme.textPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.textMd
                                    font.weight: Font.DemiBold
                                }

                                // The kind, as a soft tag in the kind's own colour.
                                Rectangle {
                                    id: kindTag
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: kindLabelText.implicitWidth + 14
                                    height: 18
                                    radius: 9
                                    color: Qt.alpha(presetRow.tint, 0.14)

                                    Text {
                                        id: kindLabelText
                                        anchors.centerIn: parent
                                        text: root.kindLabel(presetRow.kind)
                                        color: presetRow.tint
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.textXs
                                        font.weight: Font.Bold
                                    }
                                }
                            }

                            // The summary's parts ("MP4 · 1080p · 12000 kbps"), each in a chip.
                            Row {
                                spacing: 6
                                Repeater {
                                    model: presetRow.summary.split("·").map(part => part.trim()).filter(part => part !== "")
                                    delegate: Rectangle {
                                        id: factChip
                                        required property string modelData
                                        width: factText.implicitWidth + 14
                                        height: 20
                                        radius: Theme.radiusSm
                                        color: Theme.surface
                                        border.width: 1
                                        border.color: Theme.borderSubtle
                                        Text {
                                            id: factText
                                            anchors.centerIn: parent
                                            text: factChip.modelData
                                            color: Theme.textSecondary
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.textXs
                                            font.weight: Font.Medium
                                        }
                                    }
                                }
                            }
                        }

                        // Whether Routing uses it: a lit dot when it does.
                        Rectangle {
                            id: usagePill
                            anchors.right: moreButton.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            width: usageRow.width + 22
                            height: 26
                            radius: 13
                            color: presetRow.users > 0 ? Qt.alpha(Theme.success, 0.12) : "transparent"
                            border.width: 1
                            border.color: presetRow.users > 0 ? Qt.alpha(Theme.success, 0.35) : Theme.borderSubtle

                            Row {
                                id: usageRow
                                anchors.centerIn: parent
                                spacing: 7
                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 7
                                    height: 7
                                    radius: 3.5
                                    color: presetRow.users > 0 ? Theme.success : Theme.textMuted
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: presetRow.users === 0 ? qsTr("Not on Routing yet")
                                          : presetRow.users === 1 ? qsTr("Used by 1 output")
                                          : qsTr("Used by %1 outputs").arg(presetRow.users)
                                    color: presetRow.users > 0 ? Theme.textPrimary : Theme.textMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.textXs
                                    font.weight: Font.Medium
                                }
                            }
                        }

                        // The same menu as a right-click, for anyone who does not think to right-click.
                        Rectangle {
                            id: moreButton
                            objectName: "selfTestPresetMore" + presetRow.index
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30
                            height: 30
                            radius: Theme.radiusSm
                            color: moreArea.containsMouse ? Theme.chip : "transparent"
                            IconGlyph {
                                anchors.centerIn: parent
                                name: "moreVertical"
                                color: moreArea.containsMouse ? Theme.textPrimary : Theme.textMuted
                                width: 4
                                height: 14
                            }
                            MouseArea {
                                id: moreArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: (mouse) => presetRow.openMenu(moreButton, mouse.x, mouse.y)
                            }
                        }
                    }
                }
            }
        }
        MarqueeSelect {
            flickable: flick
            selection: presetPicks
            container: presetsCol
        }
    }

    // ---- MULTI-SELECTION of presets (box drag on blank space, Ctrl+click, Shift+click) ----------------
    SelectionModel { id: presetPicks; name: qsTr("Selected presets") }
    function presetKeys() {
        const out = []
        for (let i = 0; i < presetRepeater.count; ++i) {
            const row = presetRepeater.itemAt(i)
            if (row) out.push(String(row.presetId))
        }
        return out
    }
    // The picked presets' rows, bottom first (removing by row must not shift the rows still to go).
    function pickedPresetRows() {
        const rows = []
        for (let i = 0; i < presetRepeater.count; ++i) {
            const row = presetRepeater.itemAt(i)
            if (row && presetPicks.isSelected(String(row.presetId)))
                rows.push({ index: i, presetId: String(row.presetId) })
        }
        return rows.sort((a, b) => b.index - a.index)
    }
    Connections {
        target: PresetListModel
        function onRowsInserted() { presetPicks.clear() }
        function onRowsRemoved() { presetPicks.keepOnly(root.presetKeys()) }
        function onModelReset() { presetPicks.keepOnly(root.presetKeys()) }
    }
    SelectionBar {
        selection: presetPicks
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 16
        actions: [
            { id: "duplicate", label: qsTr("Duplicate") },
            { id: "delete", label: qsTr("Delete"), danger: true }
        ]
        onTriggered: (id) => {
            const rows = root.pickedPresetRows()
            if (id === "duplicate") {
                for (const r of rows)
                    PresetListModel.duplicatePreset(r.index)
                presetPicks.clear()
            } else if (id === "delete") {
                let users = 0
                for (const r of rows)
                    users += PresetListModel.usageCount(r.presetId)
                bulkPresetConfirm.rows = rows
                bulkPresetConfirm.message = users > 0
                    ? qsTr("%n output(s) on Routing use these presets. They stay on the canvas with no preset, and will not record or stream until you pick another.", "", users)
                    : qsTr("No output uses them.")
                bulkPresetConfirm.open()
            }
        }
    }
    ConfirmDialog {
        id: bulkPresetConfirm
        property var rows: []
        title: qsTr("Delete %n preset(s)?", "", bulkPresetConfirm.rows.length)
        confirmLabel: qsTr("Delete")
        onConfirmed: {
            for (const r of bulkPresetConfirm.rows)   // bottom first
                PresetListModel.removePreset(r.index)
            presetPicks.clear()
            bulkPresetConfirm.rows = []
            bulkPresetConfirm.close()
        }
        onDismissed: bulkPresetConfirm.close()
    }

    // The header's own ground — without it a scrolled card would show straight
    // through the pinned title / button (same as Styles).
    readonly property real headerHeight: headerText.height + Theme.space6 + 18
    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.headerHeight
        color: Theme.surface
    }

    Column {
        id: headerText
        anchors.left: parent.left
        anchors.leftMargin: Theme.space6
        anchors.right: addPresetBtn.left
        anchors.rightMargin: Theme.space4
        anchors.top: parent.top
        anchors.topMargin: Theme.space6
        spacing: 6
        Text {
            width: parent.width
            text: qsTr("Recording & Streaming")
            elide: Text.ElideRight
            color: Theme.textPrimary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textXl
            font.weight: Font.DemiBold
        }
        Text {
            width: parent.width
            text: qsTr("Set up how the service is recorded and streamed, then add a preset as an output in Routing.")
            wrapMode: Text.WordWrap
            color: Theme.textMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textSm
        }
    }

    PrimaryAddButton {
        id: addPresetBtn
        objectName: "selfTestAddPreset"
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: Theme.space6
        anchors.rightMargin: Theme.space6 + Theme.space2
        text: qsTr("Add preset")
        onClicked: root.openAdd("recording")
    }

    AppScrollBar {
        x: parent.width - (Theme.space6 + Theme.space2 + width) / 2
        y: Theme.space3
        height: parent.height - Theme.space6
        flickable: flick
    }

    // ---- Add / Edit preset dialog ------------------------------------------
    ModalCard {
        id: presetDialog
        objectName: "selfTestPresetDialog"
        shown: root.dlgShown
        title: root.dlgIsAdd ? qsTr("Add preset") : qsTr("Edit preset")
        subtitle: root.dlgIsAdd ? qsTr("Choose what it does, then fill in the details.")
                                : qsTr("Outputs on Routing that use this preset follow your changes.")
        cardWidth: 600
        saveText: root.dlgIsAdd ? qsTr("Add preset") : qsTr("Save Changes")
        onCancelled: root.dlgShown = false
        onAccepted: root.saveDialog()
        enterHandler: function () { return youtubeLoader.item !== null && youtubeLoader.item.takeEnter() }

        // WHAT IT DOES, as three cards. Fixed once the preset exists (the others dim).
        Row {
            id: typeRow
            width: parent.width
            spacing: 10

            Repeater {
                model: root.kinds
                delegate: ChoiceCard {
                    id: typeCard
                    required property var modelData
                    objectName: "selfTestPresetType_" + typeCard.modelData.key
                    width: (typeRow.width - typeRow.spacing * 2) / 3
                    glyph: root.kindGlyph(typeCard.modelData.key)
                    tint: root.kindTint(typeCard.modelData.key)
                    title: typeCard.modelData.label
                    note: root.kindNote(typeCard.modelData.key)
                    selected: root.dlgKind === typeCard.modelData.key
                    locked: !root.dlgIsAdd
                    onPicked: root.pickKind(typeCard.modelData.key)
                }
            }
        }

        SettingsField {
            width: parent.width
            label: qsTr("Preset name")
            placeholder: root.dlgKind === "streaming" ? qsTr("Name this preset — e.g. Sunday stream") : root.dlgKind === "audio" ? qsTr("Name this preset — e.g. Sermon audio") : qsTr("Name this preset — e.g. Sunday recording")
            // Why Add / Save was refused, right under the field (red border + text).
            error: root.errorOf("name")
            text: root.dlgName
            onTextEdited: (t) => { root.dlgName = t; root.clearError("name") }
        }

        // ---- RECORDING (picture + sound) and AUDIO (sound only): how the take is written.
        // They share the output-folder block at the foot; each has its own fields above it.
        Column {
            width: parent.width
            spacing: Theme.space4
            visible: root.dlgKind !== "streaming"

            // ---- AUDIO: which file format, and how compressed ----
            FormSection {
                width: parent.width
                visible: root.dlgKind === "audio"
                title: qsTr("File")

                Column {
                    spacing: Theme.space2
                    FieldCaption { text: qsTr("Format") }
                    Row {
                        spacing: Theme.space2
                        Repeater {
                            model: [
                                { key: "WAV", label: qsTr("WAV") },
                                { key: "M4A", label: qsTr("M4A (AAC)") },
                                { key: "MP3", label: qsTr("MP3") }
                            ]
                            delegate: SelectableChip {
                                required property var modelData
                                label: modelData.label
                                selected: root.cfgText("format") === modelData.key
                                // Greyed out when this machine has no writer for it (MP3 needs an encoder).
                                enabled: root.containerOk(modelData.key, "audio")
                                opacity: enabled ? 1 : 0.35
                                onPicked: root.setCfg("format", modelData.key)
                            }
                        }
                    }
                }

                FieldNote {
                    width: parent.width
                    visible: root.cfgText("format") === "WAV"
                    text: qsTr("WAV is uncompressed (about 11 MB a minute at 48 kHz) — it has no bitrate.")
                }
                FieldNote {
                    width: parent.width
                    visible: root.unavailableNote("audio") !== ""
                    text: root.unavailableNote("audio")
                    color: Theme.warningLight
                }
                SettingsField {
                    width: (parent.width - 16) / 2
                    visible: root.cfgText("format") !== "WAV"
                    label: qsTr("Audio bitrate")
                    error: root.errorOf("audioBitrate")
                    suffix: "kbps"
                    text: root.cfgText("audioBitrate")
                    onTextEdited: (t) => root.setCfg("audioBitrate", t)
                }
            }

            FormSection {
                width: parent.width
                visible: root.dlgKind === "recording"
                title: qsTr("File")

                Column {
                    spacing: Theme.space2
                    FieldCaption { text: qsTr("Container") }
                    Row {
                        spacing: Theme.space2
                        Repeater {
                            model: root.containers
                            delegate: SelectableChip {
                                required property string modelData
                                objectName: "selfTestContainer_" + modelData
                                label: modelData
                                // Greyed out when this build has no writer for it.
                                enabled: root.containerOk(modelData, "recording")
                                opacity: enabled ? 1 : 0.35
                                selected: root.cfgText("container") === modelData
                                onPicked: root.setCfg("container", modelData)
                            }
                        }
                    }
                }
                FieldNote {
                    objectName: "selfTestContainerNote"
                    width: parent.width
                    visible: text !== ""
                    text: root.containerNote()
                }
                // (said rather than offered as buttons: the app's media library picks the encoder itself)
                FieldNote {
                    width: parent.width
                    text: StreamingService.encoderNote
                }
                FieldNote {
                    width: parent.width
                    visible: root.unavailableNote("recording") !== ""
                    text: root.unavailableNote("recording")
                    color: Theme.warningLight
                }
            }

            FormSection {
                width: parent.width
                visible: root.dlgKind === "recording"
                title: qsTr("Quality")

                Grid {
                    width: parent.width
                    columns: 2
                    columnSpacing: 16
                    rowSpacing: 10

                    SettingsField {
                        width: (parent.width - 16) / 2
                        label: qsTr("Video bitrate")
                        error: root.errorOf("videoBitrate")
                        suffix: "kbps"
                        text: root.cfgText("videoBitrate")
                        onTextEdited: (t) => root.setCfg("videoBitrate", t)
                    }
                    SelectField {
                        width: (parent.width - 16) / 2
                        label: qsTr("Frame rate")
                        labelSize: Theme.textSub
                        value: root.cfgText("frameRate")
                        options: root.frameRates.map((f) => ({ label: f, value: f }))
                        onValuePicked: (v) => root.setCfg("frameRate", v)
                    }
                    SettingsField {
                        width: (parent.width - 16) / 2
                        label: qsTr("Audio bitrate")
                        error: root.errorOf("audioBitrate")
                        suffix: "kbps"
                        text: root.cfgText("audioBitrate")
                        onTextEdited: (t) => root.setCfg("audioBitrate", t)
                    }
                    SelectField {
                        width: (parent.width - 16) / 2
                        label: qsTr("Resolution")
                        labelSize: Theme.textSub
                        value: root.cfgText("resolution")
                        options: root.resolutions.map((f) => ({ label: f, value: f }))
                        onValuePicked: (v) => root.setCfg("resolution", v)
                    }
                }
            }

            FormSection {
                width: parent.width
                title: qsTr("Saved to")

                // Where the file lands: empty = the folder at the top of this page.
                Item {
                    width: parent.width
                    height: folderField.height

                    SettingsField {
                        id: folderField
                        anchors.left: parent.left
                        anchors.right: browseBtn.left
                        anchors.rightMargin: 10
                        label: qsTr("Output folder")
                        placeholder: root.dlgKind === "audio" ? qsTr("Default — the folder for sound recordings") : qsTr("Default — the folder for video recordings")
                        text: root.cfgText("outputFolder")
                        onTextEdited: (t) => root.setCfg("outputFolder", t)
                    }

                    Rectangle {
                        id: browseBtn
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        width: browseLabel.implicitWidth + 28
                        height: 34
                        radius: Theme.radiusMd
                        color: browseArea.containsMouse ? Theme.chip : Theme.inset
                        border.width: 1
                        border.color: Theme.border
                        Behavior on color { ColorAnimation { duration: Theme.hoverFade; easing.type: Theme.hoverEasing } }

                        Text {
                            id: browseLabel
                            anchors.centerIn: parent
                            text: qsTr("Browse…")
                            color: Theme.textSecondary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.textSm
                        }
                        MouseArea {
                            id: browseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.pickFolder()
                        }
                    }
                }

                // Where "default" is, spelled out.
                Text {
                    width: parent.width
                    visible: root.cfgText("outputFolder") === "" && RecordingService.defaultFolder !== ""
                    text: root.dlgKind === "audio" ? RecordingService.defaultAudioFolder : RecordingService.defaultFolder
                    elide: Text.ElideMiddle
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.textXs
                }

                LabeledMeter {
                    width: 260
                    label: (RecordingService.storage.freeGb ?? 0).toFixed(0) + " GB free · "
                           + (RecordingService.storage.capacityHours ?? 0).toFixed(1) + " h"
                    pct: RecordingService.storage.freePercent ?? 100
                    barColor: (RecordingService.storage.freePercent ?? 100) < 10
                                ? Theme.danger
                                : (RecordingService.storage.freePercent ?? 100) < 20
                                  ? Theme.warningLight : Theme.success
                }
            }
        }

        // ---- STREAMING: where the feed goes ----
        Column {
            width: parent.width
            spacing: Theme.space4
            visible: root.dlgKind === "streaming"

            FormSection {
                width: parent.width
                title: qsTr("Destination")

                Column {
                    width: parent.width
                    spacing: Theme.space2
                    FieldCaption { text: qsTr("Platform") }
                    Row {
                        spacing: Theme.space2
                        Repeater {
                            model: root.platforms
                            delegate: SelectableChip {
                                required property var modelData
                                label: modelData.label
                                selected: root.cfgText("platform") === modelData.key
                                onPicked: root.pickPlatform(modelData)
                            }
                        }
                    }
                }

                Row {
                    id: connectRow
                    width: parent.width
                    spacing: 10
                    visible: root.cfgText("platform") === "youtube"
                    Repeater {
                        model: [
                            { key: "account", glyph: "play", title: qsTr("Use my account"), note: qsTr("Recommended") },
                            { key: "key", glyph: "link", title: qsTr("Use a stream key"), note: qsTr("Paste it yourself") }
                        ]
                        delegate: ChoiceCard {
                            id: connectCard
                            required property var modelData
                            objectName: "selfTestYouTubeConnect_" + connectCard.modelData.key
                            width: (connectRow.width - connectRow.spacing) / 2
                            glyph: connectCard.modelData.glyph
                            tint: Theme.accentLight
                            title: connectCard.modelData.title
                            note: connectCard.modelData.note
                            selected: (root.dlgUsesAccount ? "account" : "key") === connectCard.modelData.key
                            onPicked: root.setCfg("connect", connectCard.modelData.key)
                        }
                    }
                }

                SettingsField {
                    width: parent.width
                    visible: !root.dlgUsesAccount
                    label: qsTr("Server URL")
                    error: root.errorOf("serverUrl")
                    placeholder: "rtmp://"
                    text: root.cfgText("serverUrl")
                    onTextEdited: (t) => {
                        root.setCfg("serverUrl", t)
                        // Typing a server of your own makes it a custom target.
                        if (root.cfgText("platform") !== "rtmp")
                            root.setCfg("platform", "rtmp")
                    }
                }
                SettingsField {
                    width: parent.width
                    visible: !root.dlgUsesAccount
                    label: qsTr("Stream key")
                    error: root.errorOf("streamKey")
                    echoMode: TextInput.Password
                    placeholder: "•••• •••• ••••"
                    text: root.cfgText("streamKey")
                    onTextEdited: (t) => root.setCfg("streamKey", t)
                }
            }

            // ---- YOUTUBE: the channel, its broadcasts and the chat (made only when this kind is open) ----
            Loader {
                id: youtubeLoader
                width: parent.width
                // (kept while the popup fades out, so it does not fold up on the way)
                active: (root.dlgShown || presetDialog.visible) && root.dlgKind === "streaming" && root.dlgUsesAccount
                visible: active
                sourceComponent: YouTubePanel {
                    width: youtubeLoader.width
                    presetId: root.dlgPresetId
                    isNew: root.dlgIsAdd
                }
            }

            FormSection {
                width: parent.width
                title: qsTr("What goes out")

                // The output's picture with its sound, or the sound alone.
                Column {
                    width: parent.width
                    spacing: Theme.space2
                    FieldCaption { text: qsTr("Send") }
                    Row {
                        spacing: Theme.space2
                        Repeater {
                            model: [
                                { key: "av", label: qsTr("Picture and sound") },
                                { key: "audio", label: qsTr("Sound only") }
                            ]
                            delegate: SelectableChip {
                                required property var modelData
                                objectName: "selfTestStreamFeed_" + modelData.key
                                label: modelData.label
                                selected: (root.cfgText("feed") === "audio" ? "audio" : "av") === modelData.key
                                onPicked: root.setCfg("feed", modelData.key)
                            }
                        }
                    }
                    // (said rather than offered as buttons: the app's media library picks the encoder itself)
                    FieldNote {
                        width: parent.width
                        text: root.cfgText("feed") === "audio"
                              ? qsTr("Some video platforms refuse a stream with no picture. Check that yours accepts sound only.")
                              : StreamingService.encoderNote
                    }
                }

                Grid {
                    width: parent.width
                    columns: 2
                    columnSpacing: 16
                    rowSpacing: 10

                    SettingsField {
                        width: (parent.width - 16) / 2
                        visible: root.cfgText("feed") !== "audio"
                        label: qsTr("Video bitrate")
                        error: root.errorOf("videoBitrate")
                        suffix: "kbps"
                        text: root.cfgText("videoBitrate")
                        onTextEdited: (t) => root.setCfg("videoBitrate", t)
                    }
                    SelectField {
                        width: (parent.width - 16) / 2
                        visible: root.cfgText("feed") !== "audio"
                        label: qsTr("Frame rate")
                        labelSize: Theme.textSub
                        value: root.cfgText("frameRate")
                        options: root.frameRates.map((f) => ({ label: f, value: f }))
                        onValuePicked: (v) => root.setCfg("frameRate", v)
                    }
                    SettingsField {
                        width: (parent.width - 16) / 2
                        label: qsTr("Audio bitrate")
                        error: root.errorOf("audioBitrate")
                        suffix: "kbps"
                        text: root.cfgText("audioBitrate")
                        onTextEdited: (t) => root.setCfg("audioBitrate", t)
                    }
                    SelectField {
                        width: (parent.width - 16) / 2
                        visible: root.cfgText("feed") !== "audio"
                        label: qsTr("Resolution")
                        labelSize: Theme.textSub
                        value: root.cfgText("resolution")
                        options: root.resolutions.map((f) => ({ label: f, value: f }))
                        onValuePicked: (v) => root.setCfg("resolution", v)
                    }
                }
            }
        }
    }
}
