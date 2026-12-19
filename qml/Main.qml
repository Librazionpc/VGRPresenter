import QtQuick
import QtQuick.Controls
import VGRPresenterUI
import "shortcuts"
import "components"
import "screens"
import "screens/main"
import "screens/edit"

ApplicationWindow {
    id: window
    // ---- the desktop this app opens on and scales to -------------------------
    // THE WINDOW SIZES ITSELF FROM Screen's LOGICAL SIZE, NEVER THROUGH pixelRatio (QML binding
    // loop, user-reported: "Binding loop detected for property 'pixelRatio'"). It used to divide
    // the engine's PHYSICAL widthPx by Screen.devicePixelRatio — and that ratio belongs to the
    // display the WINDOW is currently on, which this window's own geometry can change. Qt saw the
    // round trip as a cycle, and desktopWidth/uiScale/headerHeight all re-entered with it. Screen's
    // logical width already excludes the ratio, so the loop simply does not exist any more; the
    // ratio itself is still published below for the diagnostics and the checkerboard's lattice.
    readonly property real pixelRatio: Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1
    readonly property var engineDisplay: EngineBridge.primaryDisplay
    readonly property real realDisplayWidth: Screen.width > 0 ? Screen.width : window.designWidth
    readonly property real realDisplayHeight: Screen.height > 0 ? Screen.height : window.designHeight
    readonly property real desktopWidth: realDisplayWidth > 0 ? realDisplayWidth
                                          : (Screen.width > 0 ? Screen.width : 1440)
    readonly property real desktopHeight: realDisplayHeight > 0 ? realDisplayHeight
                                           : (Screen.height > 0 ? Screen.height : 900)
    readonly property real availableScreenWidth: Math.min(window.desktopWidth,
                                                          Screen.desktopAvailableWidth > 0 ? Screen.desktopAvailableWidth : window.desktopWidth)
    readonly property real availableScreenHeight: Math.min(window.desktopHeight,
                                                           Screen.desktopAvailableHeight > 0 ? Screen.desktopAvailableHeight : window.desktopHeight)
    width: Math.max(Math.min(820, availableScreenWidth), availableScreenWidth - 32)
    height: Math.max(Math.min(560, availableScreenHeight), availableScreenHeight - 64)
    minimumWidth: Math.min(820, availableScreenWidth)
    minimumHeight: Math.min(560, availableScreenHeight)
    maximumWidth: Math.max(minimumWidth, availableScreenWidth)
    maximumHeight: Math.max(minimumHeight, availableScreenHeight)

    // ---- ONE app scale, enforced on every layer -------------------------------
    readonly property real designWidth: 1440
    readonly property real designHeight: 900
    // The user's text size (Settings · General · Appearance) multiplies the scale, so
    // every surface — text included — grows together.
    readonly property real textScale: (Number(SettingsService.values["appearance.textScale"]) || 120) / 100
    readonly property real uiScale: Math.min(window.width / designWidth, window.height / designHeight) * textScale
    readonly property real canvasWidth: window.width / (uiScale || 1)
    readonly property real canvasHeight: (window.height - window.headerExtra) / (uiScale || 1)
    visible: true
    flags: Qt.Window | Qt.FramelessWindowHint
    title: (ShowService.hasShow ? ShowService.showName + (ShowService.showDirty ? " •" : "") + " — " : "") + "VGRPresenter"
    color: Theme.windowBg

    function requestBootDevices() {
        const audio = []
        for (let i = 0; i < AudioInputListModel.rowCount(); ++i) {
            const row = AudioInputListModel.getInput(i)
            if (row && row.kind === "device" && String(row.sublabel || "").trim() !== "")
                audio.push(row.sublabel)
        }
        const video = []
        const screens = []
        for (let i = 0; i < VideoSourceListModel.rowCount(); ++i) {
            const row = VideoSourceListModel.getSource(i)
            const label = String(row && row.sublabel ? row.sublabel : "").trim()
            if (label === "")
                continue
            // "screen" rows name a monitor or a captured window (both live in the screen roster) and
            // "camera" rows name a capture device. EVERY OTHER kind is not a device at all: a media row's
            // sublabel is a FILE PATH, The Table's is its own name, and an NDI source is found by the NDI
            // finder, not the camera roster. They used to be pushed here too, so each start reported
            // "Not connected this time: <your video file>, The Table" for sources that were perfectly fine.
            const kind = String(row.kind || "")
            if (kind === "screen") screens.push(label)
            else if (kind === "camera") video.push(label)
        }
        for (let i = 0; i < OutputListModel.rowCount(); ++i) {
            const row = OutputListModel.getOutput(i)
            // (The roster's display key may carry a "|…" that tells identical displays apart.)
            const screen = String(row && row.screenName ? row.screenName : "").split("|")[0].trim()
            if (screen !== "") screens.push(screen)
        }
        EngineBridge.requestUsedDevices(audio, video, screens)
    }

    // ---- The engine boot report (see Component.onCompleted) ------------------
    property bool bootReportShown: false
    function reportBoot(force) {
        if (window.bootReportShown)
            return
        if (!EngineBridge.bootSweepDone && !force)
            return
        const haveRosters = EngineBridge.audioDevices.length > 0
                            || EngineBridge.screenDevices.length > 0
                            || EngineBridge.videoDevices.length > 0
        if (!haveRosters && !force)
            return
        const boot = EngineBridge.bootSummary()
        if (boot === "" && !force)
            return
        window.bootReportShown = true
        if (boot !== "") {
            EngineBridge.log("info", "Engine", boot)
            EventBus.notify(boot, "success", qsTr("Engine"), "engine.boot",
                            EngineBridge.bootInUseDevices())
        }
    }
    // ---- A recovered crash, and whether this machine could report one -------
    property bool crashRecoveryReported: false
    property bool crashToolingNoted: false
    // The note's text, in one place: the notice that carries it and the self-test
    // that checks it was seen read the same string.
    function crashToolingNoteText() {
        return qsTr("Note: the tools that capture a crash on this machine are not working, so the report from that shutdown may be incomplete — %1")
            .arg(EngineBridge.crashToolingProblem)
    }
    function noteCrashTooling() {
        if (window.crashToolingNoted || !window.crashRecoveryReported)
            return
        if (EngineBridge.crashToolingState !== "incomplete")
            return
        window.crashToolingNoted = true
        EventBus.notify(window.crashToolingNoteText(), "error", qsTr("Stability"), "ui.crash.tooling")
    }
    Connections {
        target: EngineBridge
        function onCrashToolingChanged() { window.noteCrashTooling() }
    }

    // ---- Startup-forensics verdict self-test (VGR_FORENSICS_TEST=1) ----------
    property int forensicsTries: 0
    property int forensicsNoteTries: 0
    property bool forensicsNoteSeen: false

    // ---- The missing-device notice (the other half of the boot sweep) -------
    ModelWatch { model: AudioInputListModel; onTouched: window.requestBootDevices() }
    ModelWatch { model: VideoSourceListModel; onTouched: window.requestBootDevices() }
    ModelWatch { model: OutputListModel; onTouched: window.requestBootDevices() }

    property bool bootMissingNoticeShown: false
    function reportMissingDevices() {
        if (window.bootMissingNoticeShown)
            return
        // Same wait as the boot report: the check runs with the used sweep, so
        // an empty list before it lands means "not asked yet", not "all here".
        if (!EngineBridge.bootSweepDone)
            return
        const missing = EngineBridge.missingUsedDevices()
        if (missing.length === 0)
            return
        window.bootMissingNoticeShown = true
        const shown = missing.slice(0, 3)
        let text = qsTr("Not connected this time: %1").arg(shown.join(", "))
        if (missing.length > shown.length)
            text += qsTr(" and %1 more").arg(missing.length - shown.length)
        text += qsTr(" — the inputs that use them will read no signal until they are back (or re-pick a source in Settings · Audio & Video).")
        // Same reason as the boot summary: the toast is gone in seconds, and
        // "which device did it say was missing?" has to stay answerable.
        EngineBridge.log("warning", "Devices", text)
        // The names ARE the notice ("which device went missing?"): bold, so the
        // operator reads them without scanning the sentence around them.
        EventBus.notify(text, "warning", qsTr("Devices"), "engine.devices.missing", shown)
    }
    Connections {
        target: EngineBridge
        function onDevicesChanged() {
            window.reportBoot(false)
            window.reportMissingDevices()
        }
    }
    Timer {
        id: bootReportFallback
        interval: 6000
        onTriggered: {
            window.reportBoot(true)
            window.reportMissingDevices()
        }
    }

    property string settingsSection: "general"
    // A style another page asked to edit (Settings · Routing's double-click): the Styles page opens its editor, then clears this.
    property string pendingEditStyleId: ""
    // The Hotkeys scope Settings pushes while it is open (Esc closes it) — see
    // the settingsScrim's onVisibleChanged and qml/settings/Hotkeys.qml.
    property int settingsHotkeyScope: 0
    readonly property int headerHeight: Math.round(appHeader.height * window.uiScale)
    readonly property int menuRowHeight: Math.round(appHeader.titleRowHeight * window.uiScale)
    readonly property int headerExtra: Math.round((appHeader.height - 48) * window.uiScale)
    // "show" | "edit" | "stage" — Stage has no screen yet, so its tab click
    // is accepted but doesn't switch the view.
    property string currentView: "show"
    // The window-level layer that carries a drag between panes (DragSource / DropArea); see DragLayer.qml.
    readonly property var dragLayer: dragLayerItem

    Component.onCompleted: {
        // ON SCREEN, WHOLE. Nothing placed the window, so Windows put it at its cascade offset (~200,90 into the
        // screen) — and a window sized to the screen's width minus 32 then hung off the right edge, the close button
        // with it (measured: 176 px past a 1920 px monitor). Centred on its own screen it always fits.
        window.x = Screen.virtualX + Math.max(0, Math.round((window.availableScreenWidth - window.width) / 2))
        window.y = Screen.virtualY + Math.max(0, Math.round((window.availableScreenHeight - window.height) / 2))
        // Set the saved Outputs-page media-fit default before any take can
        // fall back to the service's startup default.
        LiveOutputService.setDefaultMediaFit(
            String(SettingsService.value("outputs.defaultMediaFit") ?? "contain"))
        try {
            OutputListModel.adoptStyleRoster(StyleListModel)
            console.log("[SELFTEST-STYLEBG] style roster hand-over done")
        } catch (e) {
            console.log("[SELFTEST-STYLEBG] style roster hand-over FAILED: " + e)
        }
        AppScale.register(window)
        EngineBridge.log("info", "Layout",
            "desktop " + Math.round(window.desktopWidth) + "x" + Math.round(window.desktopHeight)
            + " (engine " + (window.realDisplayWidth > 0
                             ? Math.round(window.realDisplayWidth) + "x" + Math.round(window.realDisplayHeight)
                             : "n/a") + " px-logical, dpr " + window.pixelRatio + ")"
            + ", window " + Math.round(window.width) + "x" + Math.round(window.height)
            + ", uiScale " + window.uiScale.toFixed(3))
        // Previous-run crash report — exactly-once (rotated aside at read).
        if (typeof pendingCrashSummary !== "undefined" && pendingCrashSummary !== "") {
            window.crashRecoveryReported = true
            EventBus.notify(
                qsTr("Recovered from an unexpected shutdown last run (%1). Details were written to the crash log.")
                    .arg(pendingCrashSummary),
                "error", qsTr("Stability"), "ui.crash.recovered")
            window.noteCrashTooling()
        }
        if (EngineBridge.bootError.length > 0)
            EventBus.notify(EngineBridge.bootError, "error", qsTr("Engine failed to boot"), "engine.boot")
        else
            window.reportBoot(false)
        bootReportFallback.restart()

        requestBootDevices()

        // Search: the Bible files are read into the engine (background thread) so verses
        // can be found.
        SearchService.loadBibles()
    }

    VGRPresenterMainScreen {
        id: showScreen
        objectName: "selfTestMainScreen"
        // The design canvas + the app's uniform scale (see uiScale above): sized
        // so the scaled screen still reaches the window's own edges.
        width: window.canvasWidth
        height: window.canvasHeight
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: window.headerExtra
        transformOrigin: Item.Top
        scale: window.uiScale
        visible: window.currentView === "show"
        // Esc on this screen: the “…” menu first (put it away), then the centre
        // page's Close — see the window's cancel binding above.
        onNewShowRequested: newShowDialog.open()
        // New dynamic show: an empty canvas, filed in its category once it has something on it.
        onEmptyShowRequested: (name, category) => {
            editScreen.newShow(name, category)
            window.currentView = "edit"
        }
        // Row click in the shows library: open that .vgr (unsaved-changes
        // guarded) and go to the Edit screen.
        onOpenShowRequested: (path) => {
            editScreen.openShowPath(path)
            window.currentView = "edit"
        }
        // The app-wide search (the splash's "Quick search" button).
        onSearchRequested: quickSearch.openSearch()
        onQuickSearchWithRequested: (query) => quickSearch.openSearch(query)
        typeAnywhere: window.currentView === "show" && !Hotkeys.surfaceOpen && !settingsScrim.visible
        onImportRequested: importDialog.open = true
        onDesignEditRequested: (kind, id) => {
            if (editScreen.openDesign(kind, id))
                window.currentView = "edit"
            else
                EventBus.notify(qsTr("That %1 no longer exists.").arg(kind), "warning", qsTr("Edit"))
        }
        onShowTemplateEditRequested: (id) => {
            if (editScreen.openDesign("template", id))
                window.currentView = "edit"
            else
                EventBus.notify(qsTr("The new template could not be opened for editing."), "warning", qsTr("Templates"))
        }
        // A Functions-pane action row's Run mark.
        onActionRunRequested: (actionId) => window.runActionById(actionId)
    }

    EditScreen {
        id: editScreen
        // Same design canvas + uniform scale as the Show screen above.
        width: window.canvasWidth
        height: window.canvasHeight
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: window.headerExtra
        transformOrigin: Item.Top
        scale: window.uiScale
        visible: window.currentView === "edit"
        // Done in the overlay / template editor: back to the library it came from.
        onDesignClosed: window.currentView = "show"
        onShowClosed: window.currentView = "show"
    }

    // What the Settings > General switches do to the running app: start-up (minimized, last show), autosave, backups,
    // crash recovery, close-to-tray. The engine keeps the settings; this carries them out.
    AppBehaviors {
        id: behaviors
        window: window
        editScreen: editScreen
    }

    // A design is only edited while the Edit screen is showing: leaving it (the Show tab) closes it, and the show that was
    // open comes back on the canvas.
    onCurrentViewChanged: {
        EngineBridge.log("info", "Navigation", "Screen: " + window.currentView)
        if (window.currentView !== "edit")
            editScreen.closeDesign()
    }
    // Switching the page while Settings is open is also "where you were" (see
    // rememberSettingsPage): the newest section is the one a resume comes back to.
    onSettingsSectionChanged: {
        window.popupOnly = ""      // (moved to another page: Settings stays)
        window.rememberSettingsPage()
    }

    function rememberSettingsPage() {
        if (!behaviors.started)
            return
        const at = settingsScrim.visible ? window.settingsSection : ""
        if (at !== String(SettingsService.values["session.lastSettingsSection"] ?? "")) {
            SettingsService.setValue("session.lastSettingsSection", at)
            EngineBridge.log("info", "Navigation",
                             at === "" ? qsTr("Settings closed") : qsTr("Settings page: ") + at)
        }
    }

    function openSettings(section) {
        if (section !== undefined)
            window.settingsSection = section
        settingsScrim.visible = true
    }
    // Straight to one style's Edit Style window, or one output's own settings on Routing.
    property int pendingEditOutputRow: -1
    function openStyleEditor(styleId) {
        const fromOutside = !settingsScrim.visible
        window.pendingEditStyleId = styleId   // (read by the Styles page the moment it exists)
        window.openSettings("styles")
        if (fromOutside)
            window.popupOnly = "styles"
    }
    function openOutputSettings(row) {
        const fromOutside = !settingsScrim.visible
        window.pendingEditOutputRow = row     // (read by the Routing page the same way)
        window.openSettings("routing")
        if (fromOutside)
            window.popupOnly = "routing"
    }
    // SETTINGS OPENED ONLY FOR ONE POPUP (the two above): closing that popup closes Settings with it, so a volunteer
    // is back where they were. Holds the page's key while that is so.
    property string popupOnly: ""
    function closePopupOnly(section) {
        if (window.popupOnly === section)
            settingsScrim.visible = false
    }

    AppHeader {
        id: appHeader
        // The design canvas + the app scale (see uiScale): the header shrinks with
        // the screens instead of reflowing into them, and spans the window.
        width: window.canvasWidth
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        transformOrigin: Item.Top
        scale: window.uiScale
        activeTab: window.currentView
        editAvailable: ShowService.hasShow
            || !!(showScreen.centerItem && showScreen.centerItem.type === "show")
        // In Settings only the menu row stays (VGRPresenter, File...).
        menuOnly: settingsScrim.visible
        onTabSelected: (tab) => {
            if (tab === "edit") {
                const item = showScreen.centerItem
                if (!ShowService.hasShow && !(item && item.type === "show"))
                    return
                if (item && item.type === "show" && item.ref !== "" && item.ref !== ShowService.showPath)
                    editScreen.openShowPath(item.ref)
            }
            if (tab === "show" || tab === "edit") {
                settingsScrim.visible = false
                window.currentView = tab
            }
        }
        onSettingsClicked: if (!settingsScrim.visible) window.openSettings("general")
        onSearchClicked: {
            settingsScrim.visible = false
            quickSearch.openSearch()
        }
    }
    Binding {
        target: ModalStack
        property: "chromeHeight"
        value: settingsScrim.visible ? window.menuRowHeight : 0
    }

    // Quick search over the show library — header button, Ctrl+K, and the menu item.
    QuickSearchDialog {
        id: quickSearch
        objectName: "selfTestQuickSearch"
        onResultChosen: (result) => window.openSearchResult(result)
    }

    // What picking a search result does. The dialog only finds things (SearchService, backed
    // by the engine); this is the one place that knows how to go to them.
    function openSearchResult(r) {
        const openT0 = Date.now()
        switch (r.kind) {
        case "show":
            showScreen.centerItem = { type: "show", ref: r.path, name: r.title, category: r.category ?? "", layout: "" }
            window.currentView = "show"
            break
        case "slide":
            editScreen.closeDesign()
            window.currentView = "edit"
            editScreen.session.refresh(r.id)
            break
        case "setting":
            window.openSettings(r.key)
            break
        case "media":
            // Show it in the Media tab, found by its name.
            window.currentView = "show"
            showScreen.showInLibrary("media", r.title)
            break
        case "table": {
            window.currentView = "show"
            showScreen.openSermonAt(r.bookId, r.chapter, r.verse, quickSearch.query)
            EventBus.notify(qsTr("Opened %1 in The Table.").arg(r.title), "success", qsTr("The Table"), "search.table.opened")
            break
        }
        case "bible": {
            // Open the SCRIPTURE tab at the verse (user call: picking a Bible result
            // used to build a slide instead — nothing took you to the passage).
            window.currentView = "show"
            showScreen.openVerseAt(r)
            EventBus.notify(qsTr("Opened %1 in Scripture.").arg(r.title), "success", qsTr("Bible"), "search.bible.opened")
            break
        }
        default:
            // Templates, overlays, categories and songs are found (the engine has them) but
            // nothing in the UI shows them yet — say so instead of doing nothing.
            EventBus.notify(qsTr("“%1” — %2. There is no screen for this yet.").arg(r.title).arg(r.subtitle),
                            "info", qsTr("Search"), "search.nodest")
        }
        // The click-to-open cost, so a sluggish pick is diagnosable from the log
        // alone (the whole synchronous path: view switch + tab switch + goTo).
        EngineBridge.log("info", "OpenTrace",
                         "openSearchResult kind=" + r.kind + " took " + (Date.now() - openT0) + "ms")
    }
    // ---- Esc = cancel, Enter = accept -------------------------------------
    readonly property bool escapeAvailable: !showScreen.typingInField
        && !editScreen.anyTextEditing
        && (window.currentView === "edit"
                ? editScreen.selectedCanvasObjects.length === 0
                : showScreen.centerItem !== null)
    // The keyboard's version of the centre page's Close row.
    function closeToHome() {
        EngineBridge.log("info", "Navigation", "Esc → home (closed the open show)")
        showScreen.centerItem = null
        window.currentView = "show"
    }
    // THE ONE ESC. A dialog or panel that is open takes it first. A show on the centre page (every form of show: a show, a
    // project item, a design, a media file...) closes on Esc even while a list's SELECTION is up — a selection is a passive
    // scope that only wants Esc, and it used to eat the press (the selection cleared, the show stayed, and the Table's and
    // Scripture's centre preview behind it could not show). The selection is cleared by the same press.
    function handleEscape() {
        const showOpen = window.currentView !== "edit" && window.escapeAvailable
        const onlySelections = Hotkeys.canCancel && !Hotkeys.surfaceOpen
        if (Hotkeys.canCancel && !(showOpen && onlySelections)) {
            Hotkeys.cancel()
            return
        }
        if (showOpen && onlySelections)
            Hotkeys.cancel()
        if (window.currentView === "edit")
            window.closeToHome()
        else
            showScreen.escapeBack()
    }
    Shortcut {
        action: "cancel"
        enabled: Hotkeys.canCancel || window.escapeAvailable
        onActivated: window.handleEscape()
    }
    Shortcut {
        action: "accept"
        enabled: Hotkeys.canAccept
        onActivated: Hotkeys.accept()
    }

    Shortcut {
        action: "search"
        onActivated: quickSearch.openSearch()
    }

    AppMenuBar {
        id: appMenuBar
        readonly property real layerScale: window.uiScale > 0 ? window.uiScale : 1
        width: window.canvasWidth
        height: window.canvasHeight
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        transformOrigin: Item.Top
        scale: layerScale
        onSettingsRequested: (section) => window.openSettings(section)
        // "New show" from either menu = the same deck reset as the Show
        // screen's buttons.
        onNewShowRequested: newShowDialog.open()
        // Show files: the engine reads/writes the .vgr (see ShowSession.qml).
        onOpenShowRequested: {
            window.currentView = "edit"
            editScreen.openShow()
        }
        onQuickSearchRequested: quickSearch.openSearch()
        onSaveShowRequested: editScreen.saveShow()
        onSaveShowAsRequested: editScreen.saveShowAs()
        onImportRequested: importDialog.open = true
        // Record…: start/stop the real engine session — the first Recording output
        // on Routing, with the preset it is wired to (Settings · Recording).
        onRecordToggled: {
            if (RecordingService.recording)
                RecordingService.stopRecording()
            else
                RecordingService.startPrimaryRecording()
        }
    }

    Shortcut {
        action: "importShow"
        enabled: !editScreen.textStyleKeysLive
        onActivated: importDialog.open = true
    }

    // Ctrl+R: File > Record… — the same toggle.
    Shortcut {
        action: "record"
        onActivated: {
            if (RecordingService.recording)
                RecordingService.stopRecording()
            else
                RecordingService.startPrimaryRecording()
        }
    }

    // Ctrl+Shift+T: the wall's timer button, on the keyboard. It is one toggle in the service, so the key,
    // the wall button and the scenario that proves the timer all press the same thing.
    Shortcut {
        action: "toggleTimer"
        enabled: !Hotkeys.canAccept
        onActivated: LiveOutputService.toggleAutoAdvance()
    }

    // Ctrl+N / O / S / Shift+S — the same actions as the File menu.
    Shortcut {
        action: "newShow"
        onActivated: {
            editScreen.newShow()
            window.currentView = "edit"
        }
    }
    Shortcut {
        action: "openShow"
        onActivated: {
            window.currentView = "edit"
            editScreen.openShow()
        }
    }
    Shortcut {
        action: "saveShow"
        onActivated: editScreen.saveShow()
    }
    Shortcut {
        action: "saveShowAs"
        onActivated: editScreen.saveShowAs()
    }

    readonly property bool textFieldFocused: window.activeFocusItem !== null
        && (window.activeFocusItem instanceof TextInput || window.activeFocusItem instanceof TextEdit)
    Repeater {
        model: {
            Deps.on(GroupListModel.rosterRevision)
            const map = GroupListModel.shortcutMap()
            return Object.keys(map).map((key) => ({ key: key, name: map[key] }))
        }
        delegate: Shortcut {
            required property var modelData
            sequence: modelData.key
            context: Qt.ApplicationShortcut
            enabled: LiveOutputService.live && !window.textFieldFocused
            onActivated: LiveOutputService.jumpToGroup(modelData.name)
        }
    }

    function runEffect(effectId, effectValue) {
        switch (effectId) {
        case "go_live": LiveOutputService.goLive(); return
        case "stop": LiveOutputService.stop(); return
        case "blackout": LiveOutputService.blackout(); return
        case "end_blackout": LiveOutputService.endBlackout(); return
        case "clear_on_air_slide": LiveOutputService.clearOnAirSlide(); return
        case "clear_slide": LiveOutputService.clearOnAirSlide(); return
        case "clear_all": LiveOutputService.clearAll(); return
        case "clear_media": LiveOutputService.clearMedia(); return
        case "clear_overlays": LiveOutputService.clearAllOverlays(); return
        case "restore_cleared": LiveOutputService.restoreCleared(); return
        case "restore_output": LiveOutputService.restoreCleared(); return
        // The key and the auto-advance timer take the SAME command: in Scroll mode that is a line step,
        // otherwise the next slide — one meaning of "Next", wherever the press comes from.
        case "next_slide": LiveOutputService.stepForward(); return
        case "previous_slide": LiveOutputService.stepBackward(); return
        case "jump_to_group": LiveOutputService.jumpToGroup(effectValue); return
        case "media_toggle_play": LiveOutputService.mediaTogglePlay(); return
        case "toggle_playing_media": LiveOutputService.mediaTogglePlay(); return
        case "media_toggle_muted": LiveOutputService.mediaToggleMuted(); return
        }
    }
    // One action, one runner: the shortcut below and the Functions pane's Run
    // mark both land here, so a click and a keypress can never diverge.
    function runActionById(actionId) {
        const row = ActionListModel.rowForId(actionId)
        if (row < 0) return
        const action = ActionListModel.getAction(row)
        const steps = action.steps && action.steps.length
            ? action.steps : [{ effectId: action.effectId, effectValue: action.effectValue }]
        for (let i = 0; i < steps.length; ++i)
            window.runEffect(steps[i].effectId, steps[i].effectValue)
    }
    Repeater {
        model: {
            Deps.on(ActionListModel.rosterRevision)
            const map = ActionListModel.shortcutMap()   // shortcut -> action id
            return Object.keys(map).map((key) => ({ key: key, actionId: map[key] }))
        }
        delegate: Shortcut {
            required property var modelData
            sequence: modelData.key
            context: Qt.ApplicationShortcut
            readonly property var action: {
                Deps.on(ActionListModel.rosterRevision)
                const row = ActionListModel.rowForId(modelData.actionId)
                return row >= 0 ? ActionListModel.getAction(row) : null
            }
            readonly property var steps: action && action.steps && action.steps.length
                ? action.steps : (action ? [{ effectId: action.effectId, effectValue: action.effectValue }] : [])
            readonly property bool canRunOffAir: steps.some((step) => step.effectId === "go_live" || step.effectId === "stop")
            enabled: action !== null && !window.textFieldFocused
                     && (LiveOutputService.live || canRunOffAir)
            onActivated: window.runActionById(modelData.actionId)
        }
    }

    // "Save changes?" over any screen; the show session asks through it.
    UnsavedChangesDialog {
        id: unsavedDialog
        saveAction: function (then) { editScreen.saveShow(then) }
        // The show session asks through this dialog (a function-valued property
        // cannot be bound with Binding, so it is handed over once).
        Component.onCompleted: editScreen.session.askUnsaved = unsavedDialog.ask
    }

    // Closing the window with unsaved changes asks first (once confirmed, it closes).
    property bool closeConfirmed: false
    onClosing: (close) => {
        // Close to tray (Settings > General > Preferences): the window hides and the app keeps running; the tray icon quits it.
        if (!window.closeConfirmed && behaviors.hidesToTray()) {
            close.accepted = false
            window.hide()
            return
        }
        if (window.closeConfirmed || !ShowService.hasShow || !ShowService.showDirty) {
            behaviors.cleanExit()
            return
        }
        close.accepted = false
        unsavedDialog.ask(function () {
            window.closeConfirmed = true
            window.close()
        })
    }

    WindowResizeHandles {
        anchors.fill: parent
        captionReserveWidth: appHeader.captionClusterWidth * window.uiScale
        captionReserveHeight: appHeader.captionClusterHeight * window.uiScale
    }

    // On top of every popup and shade: it only watches the pointer (blocking nothing), and a shade under it would
    // otherwise keep it from hearing the pointer at all, so nothing in a menu or popup lit up.
    AppCursorCatcher {
        parent: Overlay.overlay
        z: 100000
    }


    // THE KEPT POINTER MARKS (reading.keptMarks, written by CenterPreviewPage): every surface and the engine's outputs
    // mark them, from the first launch frame on.
    Item {
        visible: false
        readonly property string saved: String(SettingsService.values["reading.keptMarks"] ?? "[]")
        function push() {
            let list = []
            try { list = JSON.parse(saved) } catch (e) { list = [] }
            LiveOutputService.setKeptMarks(Array.isArray(list) ? list : [])
        }
        onSavedChanged: push()
        Component.onCompleted: push()
    }

    // A TAKEN NDI INPUT'S SOUND IS METERED whatever tab is open: the output tiles' strips read its stream meter
    // (OutputLevelSource.inputLevel). The Media pane and Audio & Video hold their own; holds are counted per label.
    Item {
        visible: false
        property string held: ""
        readonly property string want: LiveOutputService.inputKind === "ndi"
            ? String(LiveOutputService.inputLabel).trim() : ""
        function sync() {
            if (held === want)
                return
            if (held !== "")
                EngineBridge.stopStreamMeter(held)
            held = ""
            if (want !== "" && EngineBridge.platformCapabilities.audioStreamTaps === true) {
                EngineBridge.startStreamMeter(want, "ndi", want)
                held = want
            }
        }
        onWantChanged: sync()
        Component.onCompleted: sync()
    }

    // ---- Settings overlay ----
    // Shared ModalScrim: traps outside clicks and consumes wheel events so a
    // modal stays open and scrolling never leaks into the page behind.
    ModalScrim {
        id: settingsScrim
        z: 30000
        // Under the menu row, not over it: VGRPresenter, File... stay while Settings is open.
        anchors.topMargin: window.menuRowHeight
        visible: false
        blurSource: ModalStack.pageLayer ? ModalStack.pageLayer() : null
        Component.onCompleted: ModalStack.pageLayer = function() {
            return window.currentView === "edit" ? editScreen : showScreen
        }
        onDismissed: settingsScrim.visible = false
        onVisibleChanged: {
            // Opening and closing Settings is part of "where you were" (see
            // rememberSettingsPage): open records the page on screen, closed clears it.
            if (!settingsScrim.visible)
                window.popupOnly = ""
            window.rememberSettingsPage()
            // The page underneath must not answer clicks that belong to this modal.
            ModalStack.settingsOpen = settingsScrim.visible
            if (settingsScrim.visible) {
                // A menu the page lifted into the window overlay would float ABOVE this
                // card — both live in Overlay.overlay, and the menu was opened later.
                showScreen.closeContextMenus()
            }
            if (settingsScrim.visible) {
                window.settingsHotkeyScope = Hotkeys.open({
                    name: "Settings",
                    cancel: function () { settingsScrim.visible = false }
                })
            } else {
                Hotkeys.close(window.settingsHotkeyScope)
                window.settingsHotkeyScope = 0
            }
        }
        Component.onDestruction: Hotkeys.close(window.settingsHotkeyScope)

        ModalShell {
            id: settingsShell
            // The hook this card's fit scenario grabs (ModalShell has no
            // objectName of its own — the shell is the app's only one).
            objectName: "selfTestSettingsShell"
            Component.onCompleted: ModalStack.settingsShell = settingsShell
            scale: window.uiScale
            transformOrigin: Item.Center
            anchors.centerIn: parent
            currentKey: window.settingsSection
            onSectionSelected: (key) => window.settingsSection = key
            onCloseRequested: settingsScrim.visible = false
            // No Cancel / Save Changes footer: the settings sections apply as you go, and
            // the popup closes with the X or Escape.
            showFooter: false

            Loader {
                    anchors.fill: parent
                    sourceComponent: {
                        switch (window.settingsSection) {
                        case "general": return generalScreenComponent
                        case "smart": return smartConfigScreenComponent
                        case "recording": return recordingScreenComponent
                        case "plugins": return pluginsScreenComponent
                        case "styles": return stylesScreenComponent
                        case "lookfeel": return lookFeelScreenComponent
                        case "av": return audioVideoScreenComponent
                        case "routing": return routingScreenComponent
                        default: return placeholderComponent
                        }
                    }
                }
        }
    }

    // A template's pencil in a picker inside Settings: Settings gives way to that template on the Edit screen.
    function editTemplateFromSettings(id) {
        if (editScreen.openDesign("template", id)) {
            settingsScrim.visible = false
            window.currentView = "edit"
        } else {
            EventBus.notify(qsTr("That template no longer exists."), "warning", qsTr("Edit"))
        }
    }

    Component {
        id: generalScreenComponent
        GeneralScreen {
            onSectionRequested: (key) => window.settingsSection = key
        }
    }

    Component {
        id: smartConfigScreenComponent
        SmartConfigScreen {}
    }

    Component {
        id: recordingScreenComponent
        RecordingScreen {}
    }

    Component {
        id: pluginsScreenComponent
        PluginsScreen {}
    }

    Component {
        id: stylesScreenComponent
        StylesScreen {
            objectName: "stylesScreen"
            openStyleId: window.pendingEditStyleId
            onOpenStyleHandled: window.pendingEditStyleId = ""
            onStyleEditorClosed: Qt.callLater(window.closePopupOnly, "styles")
            onTemplateEditRequested: (id) => window.editTemplateFromSettings(id)
        }
    }

    Component {
        id: lookFeelScreenComponent
        AppearanceActionsScreen {
            onTemplateEditRequested: (id) => window.editTemplateFromSettings(id)
        }
    }

    Component {
        id: audioVideoScreenComponent
        AudioVideoScreen { objectName: "audioVideoScreen" }
    }

    Component {
        id: routingScreenComponent
        RoutingScreen {
            objectName: "routingScreen"
            openOutputRow: window.pendingEditOutputRow
            onOpenOutputHandled: window.pendingEditOutputRow = -1
            onOutputEditorClosed: Qt.callLater(window.closePopupOnly, "routing")
            onSectionRequested: (key) => window.settingsSection = key
            onStyleEditRequested: (styleId) => {
                window.pendingEditStyleId = styleId   // (read by the Styles page the moment it exists)
                window.settingsSection = "styles"
            }
        }
    }

    Component {
        id: placeholderComponent
        PlaceholderScreen {
            title: window.settingsSection
        }
    }

    DragLayer {
        id: dragLayerItem
        width: window.canvasWidth
        height: window.canvasHeight
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: window.headerExtra
        transformOrigin: Item.Top
        scale: window.uiScale
    }

    ToolTipLayer {
        id: toolTipLayer
        anchors.fill: parent
    }

    OutputWindowManager { id: outputWindows }

    // File > Import: every format the engine reads. Above the screens and the Settings overlay, below the toasts.
    ImportDialog {
        id: importDialog
        objectName: "selfTestImportDialog"
        // The app scale lives on the dialog's CARD (ImportDialog.qml, through the
        // AppScale singleton); scaling this root would shrink its dim backdrop.
        onClosed: importDialog.open = false
    }

    NewShowDialog {
        id: newShowDialog
        objectName: "selfTestNewShowDialog"
        // The app scale lives on the dialog's CARD (NewShowDialog.qml, through the
        // AppScale singleton); scaling this root would shrink its dim backdrop.
        onShowCreated: (path) => {
            editScreen.openShowPath(path)
            window.currentView = "edit"
        }
        onEmptyShowRequested: (name, category) => {
            editScreen.newShow(name, category)
            window.currentView = "edit"
        }
    }

    NotificationOverlay {
        // Hook for the modal-fit scenario's toast step (see the sweep below).
        objectName: "selfTestToast"
        // On the popups' own layer and above them: a notice raised by a popup (a refused save, an import) must be
        // readable while it is up.
        parent: Overlay.overlay
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        anchors.margins: Theme.space5
        scale: window.uiScale
        transformOrigin: Item.BottomRight
        z: 90000
    }

    // ---- SELF-TESTS live in qml/selftest/ (VGR_SELFTEST=1 with a scenario's own variable) ----------------------
    // Built only when the self-test driver is there (main.cpp sets `SelfTest` for a VGR_SELFTEST run of a build with
    // VGR_ENABLE_SELFTEST): an operator's launch creates none of them. They still reach every id of this file (an
    // inline Component shares its context).
    Loader {
        id: selfTestProbes
        anchors.fill: parent
        z: 100000
        active: typeof SelfTest !== "undefined" && SelfTest !== null
        sourceComponent: Component { SelfTests {} }
    }
}
