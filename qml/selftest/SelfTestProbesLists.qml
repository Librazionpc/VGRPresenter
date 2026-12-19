import QtQuick
import QtQuick.Controls
import VGRPresenterUI

// Running probes: functions, history and dynamic-show lists, item limits and screens.
// Self-test code (VGR_SELFTEST=1 only), moved out of Main.qml. The files are one object, each extending the one before
// it (after SelfTestProbesCanvas, before SelfTestProbesOutputs): properties and functions are shared through `selftest`,
// an id is file-local unless it is aliased below, and `window` / Main.qml's ids are reachable as before.
SelfTestProbesCanvas {
    id: selftest

    // ---- FUNCTIONS SECTION PROBE (VGR_SELFTEST=1 VGR_FUNCSECTION_TEST=set:<key> | check) ---------------------
    // set:<key> saves that section as a rail click does and quits; check logs the section the Functions tab opened on
    // (and what was saved) — run set, then check, across a real restart.
    Timer {
        running: typeof SelfTestFuncSection !== "undefined" && SelfTestFuncSection !== ""
        interval: 4000
        onTriggered: {
            const pane = SelfTest.findItem("selfTestFunctionsPane")
            const arg = String(SelfTestFuncSection)
            if (arg.indexOf("set:") === 0)
                SettingsService.setValue("session.lastFunctionsSection", arg.slice(4))
            console.log("[SELFTEST-FUNCSECTION] " + arg + " opened=" + (pane ? pane.section : "?")
                        + " saved=" + SettingsService.values["session.lastFunctionsSection"])
            Qt.callLater(SelfTest.quit)
        }
    }

    Timer {
        id: selfTestDynList
        running: typeof SelfTestDynList !== "undefined" && SelfTestDynList
        interval: 1500
        repeat: true
        property int tries: 0
        onTriggered: {
            const log = (s) => console.log("[SELFTEST-DYNLIST] " + s)
            const finish = () => {
                if (selftest.dlOriginal)
                    ShowService.writeShowFile(selftest.dlOriginal, selftest.dlPath)   // the show as it was
                selfTestDynList.stop()
                Qt.callLater(SelfTest.quit)
            }
            if (selftest.dlPhase === 0) {
                const hit = ShowService.libraryShows.find((s) => String(s.path).replace(/\\/g, "/").endsWith("/Sermons Notes.vgr"))
                const peek = hit ? ShowService.peekShow(String(hit.path)) : null
                if (!peek || !peek.ok) {
                    if (++selfTestDynList.tries < 30) return
                    log("result show=missing"); finish(); return
                }
                selftest.dlPath = String(hit.path)
                selftest.dlOriginal = JSON.parse(JSON.stringify(peek.show))
                const show = JSON.parse(JSON.stringify(peek.show))
                const block = (show.slides[0].blocks || []).find((b) => String(b.text ?? "").indexOf("{variable_") >= 0)
                if (block)
                    block.meta = Object.assign({}, block.meta || {}, { maxLines: 3 })
                ShowService.writeShowFile(show, selftest.dlPath)
                SelfTest.clickItem("selfTestTab_functions")
                SelfTest.findItem("selfTestFunctionsPane").section = "scenes"
                selftest.dlPhase = 1
                return
            }
            const list = SelfTest.findItem("selfTestDynamicShowsList")
            if (selftest.dlPhase === 1) {
                const items = list ? (list.model || []) : []
                log("list rows=" + items.length + " — " + items.map((s) => s.name).join(" | "))
                SelfTest.grab("selfTestFunctionsPane", "dynlist.png")
                const at = items.findIndex((s) => String(s.path) === selftest.dlPath)
                if (at < 0) { log("result row=missing"); finish(); return }
                const p = list.mapToItem(null, 80, at * 32 + 16 - list.contentY)
                SelfTest.click(p.x, p.y)
                selftest.dlPhase = 2
                return
            }
            if (selftest.dlPhase === 2) {
                const center = SelfTest.findItem("selfTestShowCenter")
                const opened = center && center.item ? String(center.item.ref) : ""
                log("clicked row -> show page opened " + (opened === selftest.dlPath ? "that show" : "'" + opened + "'")
                    + ", plays " + (center ? center.playSlides.length : 0) + " slides from " + (center ? center.slides.length : 0)
                    + " — " + (center ? center.playSlides.map((s) => s.title).join(" | ") : ""))
                SelfTest.grab("selfTestShowCenter", "dynlist_center.png")
                selftest.dlPhase = 3
                return
            }
            log("restored")
            finish()
        }
    }

    Timer {
        id: selfTestItemLimit
        running: typeof SelfTestItemLimit !== "undefined" && SelfTestItemLimit !== ""
        interval: 1500
        repeat: true
        property int tries: 0
        onTriggered: {
            const log = (s) => console.log("[SELFTEST-ITEMLIMIT] " + s)
            if (selftest.ilPhase === 0) {
                // (by its name, or by its file's — two shows may share a name)
                const want = String(SelfTestItemLimit)
                const hit = ShowService.libraryShows.find((s) => String(s.name) === want)
                    ?? ShowService.libraryShows.find((s) => String(s.path).replace(/\\/g, "/").endsWith("/" + want + ".vgr"))
                if (!hit) {
                    if (++selfTestItemLimit.tries < 30) return
                    log("result show=missing"); selfTestItemLimit.stop(); SelfTest.quit(); return
                }
                selftest.ilPath = String(hit.path)
                const peek = ShowService.peekShow(selftest.ilPath)
                if (!peek || !peek.ok) return   // (read in the background: next beat)
                selftest.ilOriginal = JSON.parse(JSON.stringify(peek.show))
                const show = JSON.parse(JSON.stringify(peek.show))
                const block = (show.slides[0].blocks || []).find((b) => String(b.text ?? "").indexOf("{variable_") >= 0)
                if (!block) { log("result variable-item=missing"); selfTestItemLimit.stop(); SelfTest.quit(); return }
                block.meta = Object.assign({}, block.meta || {}, { maxLines: 3 })
                log("variable reads " + MetadataFields.resolveVariables(String(block.text)).split("\n").length + " lines")
                ShowService.writeShowFile(show, selftest.ilPath)
                selftest.ilPhase = 1
                return
            }
            if (selftest.ilPhase === 1) {
                showScreen.showShowOnCenterPage(selftest.ilPath, String(selftest.ilOriginal.name ?? SelfTestItemLimit), "Dynamic shows")
                selftest.ilPhase = 2
                return
            }
            const center = SelfTest.findItem("selfTestShowCenter")
            if (selftest.ilPhase === 2) {
                const stored = (center.slides || [])[0]
                const kept = stored ? (stored.blocks || []).find((b) => b.meta && b.meta.maxLines > 0) : null
                log("saved meta kept maxLines=" + (kept ? kept.meta.maxLines : "none") + " dynamic=" + center.isDynamic)
                log("plays " + center.playSlides.length + " slides from " + center.slides.length + ": "
                    + center.playSlides.map((s) => JSON.stringify((s.blocks || []).map((b) => String(b.text ?? "").split("\n").length + "L")))
                                       .join(" | "))
                SelfTest.grab("selfTestShowCenter", "itemlimit.png")
                selftest.ilPhase = 3
                return
            }
            ShowService.writeShowFile(selftest.ilOriginal, selftest.ilPath)   // the show as it was
            log("restored")
            selftest.ilPhase = 4
            if (selftest.ilPhase === 4) { selfTestItemLimit.stop(); Qt.callLater(SelfTest.quit) }
        }
    }

    Timer {
        id: selfTestListSection
        running: typeof SelfTestListSection !== "undefined" && SelfTestListSection
        interval: 1200
        repeat: true
        property int tries: 0
        onTriggered: {
            const table = SelfTest.findItem("selfTestTablePane")
            const bible = SelfTest.findItem("selfTestScripturePane")
            const log = (s) => console.log("[SELFTEST-LISTSECTION] " + s)
            switch (selftest.lsPhase) {
            case 0:
                if ((!table || !table.hasSidebarRows) && ++selfTestListSection.tries < 30)
                    return
                SelfTest.clickItem("selfTestTab_table")
                table.section = "favourite"
                break
            case 1:
            case 3: {
                const name = table.activeSection
                log(name + ": fullWidth=" + table.fullWidthSection + " rows=" + table.sectionRows.length
                    + " days=" + JSON.stringify(table.listDayOptions.map((d) => d.name + ":" + d.count)))
                SelfTest.grab("selfTestTablePane", "list_" + name + ".png")
                if (table.listDayOptions.length > 0) {
                    table.setListDay(String(table.listDayOptions[0].start))
                    log(name + ": picked " + table.listDayOptions[0].name + " -> rows=" + table.sectionRows.length)
                    table.setListDay("all")
                }
                if (selftest.lsPhase === 1)
                    table.section = "frequent"
                break
            }
            case 2:
                break   // (a beat for the Frequently used list)
            case 4:
                SelfTest.clickItem("selfTestTab_scripture")
                bible.section = "history"
                break
            case 5: {
                const row = bible.sectionRows.find((r) => String(r.bookId) === "GEN" && Number(r.chapter) === 1)
                if (!row) {
                    log("history: no Genesis 1 row")
                    selftest.lsPhase = 99
                    return
                }
                selftest.lsNote = { row: Object.assign({}, row), before: bible.partsTextOf(row) }
                ScriptureService.setPartReadIncluded("GEN", 1, 10, false)
                break
            }
            case 6:
                log("history: verses " + selftest.lsNote.before + " -> after switching 10 off: " + bible.partsTextOf(selftest.lsNote.row))
                ScriptureService.setPartReadIncluded("GEN", 1, 10, true)
                break
            case 7:
                log("history: -> after switching 10 on again: " + bible.partsTextOf(selftest.lsNote.row))
                selftest.lsPhase = 99
                return
            default:
                selfTestListSection.stop()
                SelfTest.quit()
                return
            }
            selftest.lsPhase++
        }
    }

    // ---- HISTORY LIST PROBE (VGR_SELFTEST=1 VGR_HISTVIEW_TEST=1): what Scripture's History lists ----
    Timer {
        id: selfTestHistView
        running: typeof SelfTestHistView !== "undefined" && SelfTestHistView
        interval: 4000
        repeat: true
        property int phase: 0
        property int tries: 0
        onTriggered: {
            const pane = SelfTest.findItem("selfTestScripturePane")
            if (phase === 0) {
                if ((!pane || !pane.canPush) && ++tries < 30)
                    return
                SelfTest.clickItem("selfTestTab_scripture")
                pane.section = "history"
                phase = 1
                return
            }
            const rows = pane.sectionRows || []
            const listed = () => "saved=" + pane.historyAllRows.length + " listed=" + rows.length
                    + " rail=" + (pane.sidebarRows || []).map((r) => r.count).join("/")
                    + " day=" + pane.effectiveDayName + " from=" + pane.historyFromMin
                    + " to=" + pane.historyToMin + " keys=" + rows.map((r) => r.key).join(",")
            if (phase === 1) {
                console.log("[SELFTEST-HISTVIEW] before " + listed())
                // A chapter the record has never held, used while History is open.
                pane.noteSermonUsed("OBA", 1)
                phase = 2
                return
            }
            if (phase === 2) {
                console.log("[SELFTEST-HISTVIEW] after " + listed())
                console.log("[SELFTEST-HISTVIEW] newChapterListed=" + rows.some((r) => r.key === "OBA:1"))
                SelfTest.grabWindow("", "hist_view.png")
                // Entries exist but none in the time window: the empty text must say that.
                pane.historyFromMin = 0
                pane.historyToMin = 1
                phase = 3
                return
            }
            console.log("[SELFTEST-HISTVIEW] window listed=" + rows.length + " empty=\"" + pane.sectionEmptyText() + "\"")
            stop()
            SelfTest.quit()
        }
    }

    // TWO HDMI OUTPUTS ON TWO DISPLAYS (VGR_SCREENS_TEST=1, needs two displays; VGR_TWIN_SCREENS=1 makes
    // them report one name): each output keeps its own display and its window is exactly that display — also
    // with an oversized resolution saved, and after the window is dragged onto the other display.
    Timer {
        id: selfTestScreens
        running: typeof SelfTestScreens !== "undefined" && SelfTestScreens
        interval: 3000
        repeat: true
        property int phase: 0
        property var rows: []
        function report(label) {
            const wins = SelfTest.windows()
            for (const row of rows) {
                const d = OutputListModel.displayFor(row)
                const w = wins.find((x) => x.objectName === "outputWindow_" + row)
                const g = w ? w.geometry : ({})
                console.log("[SELFTEST-SCREENS] " + label + " output='" + OutputListModel.getOutput(row).name
                            + "' key='" + OutputListModel.getOutput(row).screenName
                            + "' display=" + d.x + "," + d.y + " " + d.width + "x" + d.height
                            + " window=" + g.x + "," + g.y + " " + g.width + "x" + g.height
                            + " onIt=" + (g.x === d.x && g.y === d.y && g.width === d.width && g.height === d.height))
            }
        }
        onTriggered: {
            if (phase === 0) {
                const hdmi = []
                for (let i = 0; i < OutputListModel.rowCount(); ++i) {
                    const o = OutputListModel.getOutput(i)
                    if (o.kind === "HDMI" && o.enabled !== false)
                        hdmi.push(i)
                }
                const displays = OutputListModel.displays()
                console.log("[SELFTEST-SCREENS] displays=" + displays.map((d) => d.name).join(" ; ") + " hdmiOutputs=" + hdmi.length)
                if (displays.length < 2 || hdmi.length < 2) {
                    stop()
                    SelfTest.quit()
                    return
                }
                rows = [hdmi[0], hdmi[1]]
                OutputListModel.setScreenName(rows[0], displays[0].name)
                OutputListModel.setScreenName(rows[1], displays[1].name)
                OutputListModel.setResolution(rows[0], "3840 × 2160")   // bigger than the display
                outputWindows.selfTestForceVisible = true
                phase = 1
                return
            }
            if (phase === 1) {
                report("placed")
                // What Windows does when a cable drops: the second window lands on the first display.
                const other = OutputListModel.displayFor(rows[0])
                const win = outputWindows.objectAt(rows[1])
                win.x = other.x
                win.y = other.y
                phase = 2
                return
            }
            report("after-move")
            outputWindows.selfTestForceVisible = false
            stop()
            SelfTest.quit()
        }
    }

    // THE SCREEN WARNINGS (VGR_SCREENHEALTH_TEST=1, needs two displays): each fault is made on purpose and
    // the output's warning read back; the healthy steps must report nothing.
    Timer {
        id: selfTestScreenHealth
        running: typeof SelfTestScreenHealth !== "undefined" && SelfTestScreenHealth
        interval: 7000
        repeat: true
        property int step: 0
        property int a: -1
        property int b: -1
        function report(label, expected) {
            const of = (row) => (OutputListModel.screenProblems[String(OutputListModel.getOutput(row).id)] || {}).code || "ok"
            const got = of(a) + "," + of(b)
            console.log("[SELFTEST-HEALTH] " + label + " got=" + got + " expected=" + expected
                        + " pass=" + (got === expected) + " live=" + LiveOutputService.live
                        + " frames=" + outputWindows.objectAt(a).framesDrawn + "/" + outputWindows.objectAt(b).framesDrawn)
        }
        onTriggered: {
            ++step
            if (step === 1) {
                const hdmi = []
                for (let i = 0; i < OutputListModel.rowCount(); ++i) {
                    const o = OutputListModel.getOutput(i)
                    if (o.kind === "HDMI" && o.enabled !== false)
                        hdmi.push(i)
                }
                const displays = OutputListModel.displays()
                if (displays.length < 2 || hdmi.length < 2) {
                    console.log("[SELFTEST-HEALTH] needs two displays and two HDMI outputs")
                    stop()
                    SelfTest.quit()
                    return
                }
                a = hdmi[0]
                b = hdmi[1]
                OutputListModel.setScreenName(a, displays[0].name)
                OutputListModel.setScreenName(b, displays[1].name)
                // On top, so that whatever is already open on that display cannot upset the healthy steps
                // (the covering window of the "covered" step is also on-top, and newer).
                OutputListModel.setStayOnTop(a, true)
                OutputListModel.setStayOnTop(b, true)
                LiveOutputService.goLive()
            } else if (step === 2) {
                report("healthy", "ok,ok")
            } else if (step === 3) {
                report("still-healthy", "ok,ok")
                outputWindows.objectAt(b).dismissed = true   // what Esc / double-click does
            } else if (step === 4) {
                report("window-closed", "ok,closed")
                SelfTest.clickItem("selfTestTileKind" + b)   // the real path: a click on the tile's warning
            } else if (step === 5) {
                report("restored-by-click", "ok,ok")
                outputWindows.objectAt(b).showMinimized()
            } else if (step === 6) {
                report("minimised", "ok,minimised")
                SelfTest.clickItem("selfTestTileKind" + b)
            } else if (step === 7) {
                report("restored-by-click", "ok,ok")
                // The runner now puts ANOTHER PROGRAM'S window over the second display (the app's own
                // window cannot go above its output windows).
                console.log("[SELFTEST-HEALTH] cover-now owned=" + (outputWindows.objectAt(b).transientParent !== null))
            } else if (step === 8) {
                report("covered", "ok,covered")
                SelfTest.grabWindow("", "screen_health.png")
                LiveOutputService.goLive()
            } else if (step === 9) {
                report("go-live-again", "ok,ok")
                OutputListModel.setScreenName(b, "Unplugged projector|sn:none")
            } else if (step === 10) {
                report("unplugged", "ok,gone")
                // The app's OWN window over an output (a is on the app's display).
                OutputListModel.setStayOnTop(a, false)
                SelfTest.activate()
                window.raise()
            } else {
                report("app-window-over-output", "covered,gone")
                stop()
                SelfTest.quit()
            }
        }
    }

    Timer {
        id: selfTestRecScreen
        running: typeof SelfTestRecScreen !== "undefined" && SelfTestRecScreen
        interval: 2500
        repeat: true
        property int step: 0
        function toBottom() {
            const dialog = SelfTest.findItem("selfTestPresetDialog")
            const f = dialog ? dialog.contentFlickable : null
            if (f)
                f.contentY = Math.max(0, f.contentHeight - f.height)
            console.log("[SELFTEST-RECSCREEN] dialog content=" + (f ? Math.round(f.contentHeight) : "?")
                        + " view=" + (f ? Math.round(f.height) : "?"))
        }
        // Nothing is ever saved: every popup is left with Cancel.
        onTriggered: {
            const shot = (name) => SelfTest.grabWindow("", name)
            switch (step) {
            case 0: window.openSettings("recording"); break
            case 1: shot("recscreen.png"); SelfTest.clickItem("selfTestPresetMore0"); break
            case 2: shot("recscreen_menu.png"); SelfTest.clickItem("selfTestPresetMore0"); break
            case 3: SelfTest.clickItem("selfTestAddPreset"); break
            case 4: shot("recform_recording.png"); toBottom(); break
            case 5: shot("recform_recording_end.png"); SelfTest.clickItem("selfTestPresetDialog_cancel"); break
            case 6: SelfTest.clickItem("selfTestAddPreset"); break
            case 7: SelfTest.clickItem("selfTestPresetType_audio"); break
            case 8: shot("recform_audio.png"); SelfTest.clickItem("selfTestPresetType_streaming"); break
            case 9: shot("recform_streaming.png"); toBottom(); break
            case 10: shot("recform_streaming_end.png"); SelfTest.clickItem("selfTestPresetDialog_cancel"); break
            case 11: {
                const page = SelfTest.findItem("selfTestRecordingScreen")
                if (page)
                    page.openEdit(0)
                console.log("[SELFTEST-RECSCREEN] edit page-found=" + (page !== null))
                break
            }
            case 12: shot("recform_edit.png"); SelfTest.clickItem("selfTestPresetDialog_cancel"); break
            default: stop(); SelfTest.quit()
            }
            ++step
        }
    }

    // Opens every popup in turn and photographs it (build/popup_<name>.png). Nothing is saved: each one is
    // left the way Cancel leaves it.
    Timer {
        id: selfTestPopups
        running: typeof SelfTestPopups !== "undefined" && SelfTestPopups
        interval: 1400
        repeat: true
        property int index: 0
        property int phase: 0
        property var current: null
        property var jobs: []

        property Timer pencilClick: Timer {
            id: pencilClick
            interval: 600   // the card has faded in
            onTriggered: {
                SelfTest.activate()   // a real click lands only on the window in front
                SelfTest.clickItem("selfTestStyleCard0_edit")
            }
        }
        function make(type) { return Qt.createQmlObject("import VGRPresenterUI\n" + type + " {}", window.contentItem) }
        function item(name) { return SelfTest.findItem(name) }
        // A component with an `open` flag.
        function flagged(name, type, setup) {
            return { name: name, show: () => {
                         const d = make(type)
                         if (setup) setup(d)
                         d.open = true
                         return d
                     }, hide: (d) => { d.open = false; d.destroy() } }
        }
        // A component with open() / close().
        function called(name, type, show) {
            return { name: name, show: () => { const d = make(type); show(d); return d },
                     hide: (d) => { d.close(); d.destroy() } }
        }
        // A popup that belongs to a settings page.
        function paged(name, section, screen, dialog, show) {
            return { name: name, section: section, show: () => {
                         const page = screen === "" ? null : item(screen)
                         show(page)
                         return dialog === "" ? null : item(dialog)
                     }, hide: (d) => { if (d) d.cancelled() } }
        }
        function build() {
            return [
                called("confirm", "ConfirmDialog", (d) => {
                    d.title = "Delete show?"; d.message = "\"Amazing Grace\" will be moved out of the library."; d.open() }),
                called("name", "NameDialog", (d) => { d.title = "New category"; d.placeholder = "e.g. Youth"; d.open("") }),
                flagged("template", "TemplatePickerModal", (d) => {
                    d.contentType = "shows"; d.contentTypeLabel = "Shows"
                    d.templates = TemplateLibraryService.designs().map((t) => ({
                        key: t.id, name: t.name, color: t.color, category: t.category, categoryName: t.category })) }),
                flagged("style", "StylePickerModal"),
                flagged("colour", "BackgroundColorModal"),
                flagged("clock", "ClockSourceModal"),
                flagged("timer", "TimerSourceModal"),
                flagged("shape", "ShapeSourceModal"),
                flagged("bus_pick", "BusSourceModal"),
                flagged("bus_new", "BusSourceModal", (d) => d.mode = "newBus"),
                called("newshow", "NewShowDialog", (d) => d.open()),
                flagged("import", "ImportDialog"),
                called("groups", "ManageGroupsModal", (d) => d.open()),
                called("actions", "ManageActionsModal", (d) => d.open()),
                called("speakers", "SpeakerSettingsDialog", (d) => d.openSettings()),
                called("matrix", "RoutingMatrixModal", (d) => { d.inputName = "Pulpit mic"; d.channelCount = 2; d.open() }),
                called("health", "ResourceHealthModal", (d) => d.open()),
                paged("edit_audio", "av", "audioVideoScreen", "selfTestEditAudioDialog", (p) => p.openEditAudio(0)),
                paged("edit_video", "av", "audioVideoScreen", "selfTestEditVideoDialog", (p) => p.openEditVideo(0)),
                paged("add_bus", "av", "audioVideoScreen", "selfTestBusDialog", (p) => p.openAddBus()),
                paged("add_source", "av", "audioVideoScreen", "selfTestAddSourceDialog", (p) => p.openAddSource("audio")),
                paged("edit_style", "styles", "stylesScreen", "selfTestEditStyleDialog", (p) => p.openEditStyle(0)),
                paged("out_hdmi", "routing", "routingScreen", "selfTestRoutingOutputDialog", (p) => {
                    p.openAddOutput("HDMI")
                    // A pick in the Resolution list must reach the form (the dialog is cancelled afterwards).
                    Qt.callLater(() => {
                        const menu = item("selfTestScreenRes_menu")
                        if (menu)
                            menu.itemActivated("1280 × 720", ({}))
                        console.log("[SELFTEST-POPUPS] screen-res menu=" + (menu !== null) + " form=" + p.outRes)
                    })
                }),
                paged("out_ndi", "routing", "routingScreen", "selfTestRoutingOutputDialog", (p) => p.openAddOutput("NDI")),
                paged("out_rec", "routing", "routingScreen", "selfTestRoutingOutputDialog", (p) => p.openAddOutput("REC")),
                paged("backups", "general", "", "selfTestBackupsDialog", () => { const d = item("selfTestBackupsDialog"); if (d) d.open() }),
                // The Styles column's own + : Select style must open from it.
                paged("routing_style_plus", "routing", "routingScreen", "selfTestStylePicker", (p) => p.beginAdd(1, null)),
                called("search", "QuickSearchDialog", (d) => d.openSearch()),
                called("search_results", "QuickSearchDialog", (d) => d.openSearch("amazing grace")),
                flagged("media", "MediaSourceModal"),
                called("unsaved", "UnsavedChangesDialog", (d) => d.open()),
                called("newshow_lyrics", "NewShowDialog", (d) => { d.open(); d.stage = "text" }),
                // The pencil on a style in Select style: a real click must land on that style's Edit window.
                { name: "style_pencil", section: "routing", show: () => {
                      item("routingScreen").beginAdd(1, null)
                      pencilClick.start()
                      return {}
                  }, hide: () => {
                      const edit = item("selfTestEditStyleDialog")
                      console.log("[SELFTEST-POPUPS] style-pencil section=" + window.settingsSection
                                  + " edit-open=" + (edit !== null && edit.shown))
                      if (edit)
                          edit.cancelled()
                  } },
                // Stacking: a popup a page switches on (Edit style) must come up above one already open.
                { name: "stack_order", section: "styles", show: () => {
                      const first = make("ResourceHealthModal")
                      first.open()
                      item("stylesScreen").openEditStyle(0)
                      const second = item("selfTestEditStyleDialog")
                      Qt.callLater(() => console.log("[SELFTEST-POPUPS] stack-order first=" + first.z
                                                     + " later=" + second.z + " ok=" + (second.z > first.z)))
                      return { first: first, second: second }
                  }, hide: (d) => { d.second.cancelled(); d.first.close(); d.first.destroy() } }
            ]
        }
        // Phase 0 gets to the page, 1 opens, 2 photographs (and scrolls), 3 photographs the end and closes.
        onTriggered: {
            if (jobs.length === 0)
                jobs = build()
            if (index >= jobs.length) {
                stop()
                SelfTest.quit()
                return
            }
            const job = jobs[index]
            if (phase === 0) {
                if (job.section)
                    window.openSettings(job.section)
                phase = 1
            } else if (phase === 1) {
                try {
                    current = job.show()
                    console.log("[SELFTEST-POPUPS] " + job.name + " opened=" + (current !== null))
                } catch (e) {
                    current = null
                    console.log("[SELFTEST-POPUPS] " + job.name + " FAILED " + e)
                }
                phase = 2
            } else if (phase === 2) {
                SelfTest.grabWindow("", "popup_" + job.name + ".png")
                const f = current && current.contentFlickable ? current.contentFlickable : null
                if (f && f.contentHeight > f.height + 4) {
                    f.contentY = f.contentHeight - f.height
                    phase = 3
                } else {
                    phase = 4
                }
            } else {
                if (phase === 3)
                    SelfTest.grabWindow("", "popup_" + job.name + "_end.png")
                if (current)
                    job.hide(current)
                current = null
                phase = 0
                ++index
            }
        }
    }

    Timer {
        id: selfTestHistClick
        running: typeof SelfTestHistClick !== "undefined" && SelfTestHistClick
        interval: 1500
        repeat: true
        property int tries: 0
        onTriggered: {
            const pane = SelfTest.findItem("selfTestTablePane")
            if (selftest.hcPhase === 0) {
                if ((!pane || !pane.canPush) && ++selfTestHistClick.tries < 30)
                    return
                SelfTest.clickItem("selfTestTab_table")   // the real path: the tab button
                pane.section = "history"
                selftest.hcPhase = 1
                return
            }
            const row = SelfTest.findItem("historyRow_table_0")
            if (selftest.hcPhase === 1) {
                if (!row) {
                    console.log("[SELFTEST-HISTCLICK] result row=missing section=" + pane.section)
                    selfTestHistClick.stop()
                    SelfTest.quit()
                    return
                }
                // Open the row's paragraphs: the click goes on the first paragraph's LINE (its text, right of its switch).
                pane.historyExpandedKey = String(row.row.key)
                selftest.hcPhase = 2
                return
            }
            if (selftest.hcPhase === 2) {
                const first = (row.paragraphs || [])[0]
                if (!first) {
                    console.log("[SELFTEST-HISTCLICK] result paragraphs=none")
                    selfTestHistClick.stop()
                    SelfTest.quit()
                    return
                }
                // (the row is destroyed when the page leaves History: keep what is needed after the click)
                selftest.hcBefore = { number: Number(first.number), picked: first.picked === true, section: pane.section,
                                    rowData: Object.assign({}, row.row) }
                const p = row.mapToItem(null, 300, row.headHeight + row.partHeight / 2)
                SelfTest.click(p.x, p.y)
                selftest.hcPhase = 3
                return
            }
            const b = selftest.hcBefore
            const after = (pane.paragraphsOf(b.rowData) || []).find((x) => Number(x.number) === b.number)
            console.log("[SELFTEST-HISTCLICK] result paragraph " + b.number + " switch " + b.picked + " -> "
                        + (after ? after.picked === true : "?") + " section " + b.section + " -> " + pane.section
                        + " selected=" + JSON.stringify(pane.selected))
            selfTestHistClick.stop()
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestMakeShow
        running: typeof SelfTestMakeShow !== "undefined" && SelfTestMakeShow !== ""
        interval: 1500
        repeat: true
        property int tries: 0
        onTriggered: {
            const pane = SelfTest.findItem(SelfTestMakeShow === "table" ? "selfTestTablePane" : "selfTestScripturePane")
            if (selftest.msPhase === 0) {
                if ((!pane || !pane.canPush) && ++selfTestMakeShow.tries < 30)
                    return
                pane.section = "history"
                selftest.msPhase = 1
                return
            }
            if (selftest.msPhase === 1) {
                console.log("[SELFTEST-MAKESHOW] canBuildShow=" + pane.canBuildShow + " day=" + pane.readsShowDayLabel())
                pane.buildShowFromReads()
                selftest.msPhase = 2
                return
            }
            if (selftest.msPhase < 4) {   // (the write and the rename are document jobs: two beats)
                ++selftest.msPhase
                return
            }
            for (const s of ShowService.libraryShowsIn("Converted history")) {
                const peek = ShowService.peekShow(String(s.path))
                const slides = peek && peek.ok && peek.show ? (peek.show.slides ?? []) : []
                console.log("[SELFTEST-MAKESHOW] show \"" + s.name + "\" slides=" + slides.length + " — "
                            + slides.map((x) => String(x.ref ?? x.title ?? "")).join(" | "))
            }
            selfTestMakeShow.stop()
            SelfTest.quit()
        }
    }

    Timer {
        id: selfTestShowFit
        running: typeof SelfTestShowFit !== "undefined" && SelfTestShowFit !== ""
        interval: 1500
        repeat: true
        property int tries: 0
        onTriggered: {
            const name = String(SelfTestShowFit)
            if (selftest.sfPhase === 0) {
                const hit = ShowService.libraryShows.find((s) => String(s.name) === name)
                if (!hit) {
                    if (++selfTestShowFit.tries < 30)
                        return
                    console.log("[SELFTEST-SHOWFIT] result show=missing name=" + name)
                    selfTestShowFit.stop()
                    SelfTest.quit()
                    return
                }
                showScreen.showShowOnCenterPage(String(hit.path), String(hit.name), String(hit.category ?? ""))
                console.log("[SELFTEST-SHOWFIT] opened " + hit.path + " category=" + hit.category)
                selftest.sfPhase = 1
                return
            }
            const center = SelfTest.findItem("selfTestShowCenter")
            if (selftest.sfPhase === 1) {
                if (!center || !center.show) {
                    if (++selfTestShowFit.tries < 40)
                        return
                }
                const slides = center ? (center.slides ?? []) : []
                console.log("[SELFTEST-SHOWFIT] slides=" + slides.length + " template=" + (center ? center.showTemplateId : "-")
                            + " dynamic=" + (center ? center.isDynamic : "-"))
                for (let i = 0; i < Math.min(3, slides.length); ++i) {
                    const composed = LiveOutputService.previewWithActiveStyle(center.renderSlide(slides[i]))
                    for (const b of (composed.blocks ?? []))
                        if (String(b.kind) === "text")
                            console.log("[SELFTEST-SHOWFIT] slide " + i + " box " + Number(b.width).toFixed(0) + "x" + Number(b.height).toFixed(0)
                                        + " at " + Number(b.x).toFixed(0) + "," + Number(b.y).toFixed(0)
                                        + " fontSize=" + (b.meta ? b.meta.fontSize : "-") + " autoSize=" + (b.meta ? b.meta.autoSize : "-")
                                        + " family=" + (b.meta ? b.meta.fontFamily : "-") + " lineGap=" + (b.meta ? b.meta.lineGap : "-")
                                        + " lineHeight=" + (b.meta ? b.meta.lineHeight : "-") + " padding=" + (b.style ? b.style.padding : "-")
                                        + " lines=" + String(b.text ?? "").split("\n").length
                                        + " text=" + JSON.stringify(String(b.text ?? "").slice(0, 60)))
                }
                selftest.sfPhase = 2
                return
            }
            if (selftest.sfPhase === 2) {
                SelfTest.grab("selfTestShowCenter", "showfit.png")
                // ON AIR: the slide as GO LIVE sends it (renderSlide(..., true)), composed per output with that
                // output's own style — what each monitor tile and output screen draws.
                const slide = (center.slides ?? [])[1]
                const rows = []
                for (let r = 0; r < OutputListModel.rowCount(); ++r) {
                    const o = OutputListModel.getOutput(r)
                    if (!o || !slide)
                        continue
                    const composed = LiveOutputService.previewWithStyle(center.renderSlide(slide, true), String(o.styleId ?? ""))
                    rows.push({ name: String(o.name), composed: composed })
                    for (const b of (composed.blocks ?? []))
                        if (String(b.kind) === "text")
                            console.log("[SELFTEST-SHOWFIT] output '" + o.name + "' style=" + o.styleId
                                        + " box " + Number(b.width).toFixed(0) + "x" + Number(b.height).toFixed(0)
                                        + " fontSize=" + (b.meta ? b.meta.fontSize : "-") + " autoSize=" + (b.meta ? b.meta.autoSize : "-")
                                        + " bind=" + b.bind + " lines=" + String(b.text ?? "").split("\n").length
                                        + " text=" + JSON.stringify(String(b.text ?? "").slice(0, 40)))
                }
                showFitOutputs.model = rows
                selftest.sfPhase = 3
                return
            }
            if (selftest.sfPhase === 3) {
                for (let i = 0; i < showFitOutputs.count; ++i)
                    SelfTest.grab("showFitOutput" + i, "showfit_out" + i + ".png")
                showFitOutputs.model = []
                // ON AIR FOR REAL, in Slide mode, then in Scroll mode: the monitor tiles are photographed each time.
                LiveOutputService.scrollMode = false
                LiveOutputService.goLiveWithSlides(String(center.item.name), [center.renderSlide((center.slides ?? [])[1], true)])
                selftest.sfPhase = 4
                return
            }
            if (selftest.sfPhase === 4 || selftest.sfPhase === 6) {
                const mode = selftest.sfPhase === 4 ? "slide" : "scroll"
                for (let i = 0; i < OutputListModel.rowCount(); ++i)
                    if (SelfTest.itemVisible("selfTestMonitorTile" + i))
                        SelfTest.grab("selfTestMonitorTile" + i, "showfit_live_" + mode + "_" + i + ".png")
                console.log("[SELFTEST-SHOWFIT] live " + mode + " scrollMode=" + LiveOutputService.scrollMode
                            + " live=" + LiveOutputService.live)
                // HELD ON AIR for the NDI grab (tools/selftest/run_show_frames.sh waits for this marker, then grabs
                // the real NDI frame to compare with the tiles just photographed).
                EngineBridge.log("info", "SelfTestShowFit", "SHOWFITGRAB phase=" + mode)
                selftest.sfHoldUntil = Date.now() + 10000
                selftest.sfPhase = selftest.sfPhase === 4 ? 41 : 61
                return
            }
            if (selftest.sfPhase === 41 || selftest.sfPhase === 61) {
                if (Date.now() < selftest.sfHoldUntil)
                    return
                if (selftest.sfPhase === 41) {
                    // SCROLL THE WAY THE SHOW PAGE DOES IT: a click on the slide (takeSlideLive stages the whole show
                    // as one passage with the Shows tab's max-words budget), then GO LIVE.
                    LiveOutputService.scrollMode = true
                    center.takeSlideLive(1, (center.slides ?? [])[1], null)
                    selftest.sfPhase = 51
                    return
                }
                selftest.sfPhase = 7
            }
            if (selftest.sfPhase === 51) {
                LiveOutputService.goLive()
                selftest.sfPhase = 5
                return
            }
            if (selftest.sfPhase === 5) {
                selftest.sfPhase = 6   // (one beat for Scroll mode's column to settle)
                return
            }
            if (selftest.sfPhase === 7) {
                // SPLIT LONG VERSES at 20 words: the Show page presents the long slides in numbered parts.
                LiveOutputService.scrollMode = false
                LiveOutputService.stop()
                selftest.sfSplitWas = [SettingsService.value("shows.splitLongVerses"), SettingsService.value("shows.wordsPerSlide")]
                SettingsService.setValue("shows.splitLongVerses", true)
                SettingsService.setValue("shows.wordsPerSlide", 20)
                selftest.sfPhase = 8
                return
            }
            if (selftest.sfPhase === 8) {
                console.log("[SELFTEST-SHOWFIT] split at 20 words: " + center.playSlides.length + " slides from "
                            + center.slides.length + " — " + center.playSlides.map((s) => s.title).join(" | "))
                SelfTest.grab("selfTestShowCenter", "showfit_split.png")
                selftest.sfPhase = 9
                return
            }
            SettingsService.setValue("shows.splitLongVerses", selftest.sfSplitWas[0] === true)
            SettingsService.setValue("shows.wordsPerSlide", Number(selftest.sfSplitWas[1]) > 0 ? Number(selftest.sfSplitWas[1]) : 40)
            selfTestShowFit.stop()
            SelfTest.quit()
        }
    }

    // (the probe's per-output pictures: one DesignPreview per output, as its monitor tile draws it)
    Column {
        z: 100002
        x: 20; y: 20
        visible: typeof SelfTestShowFit !== "undefined" && SelfTestShowFit !== ""
        spacing: 6
        Repeater {
            id: showFitOutputs
            model: []
            delegate: Rectangle {
                required property var modelData
                required property int index
                objectName: "showFitOutput" + index
                width: 480
                height: StageGrid.heightForWidth(width)
                color: "#000"
                clip: true
                DesignPreview {
                    width: parent.width
                    showBindPlaceholders: false
                    showCheckerboard: false
                    blocks: modelData.composed.blocks ?? []
                    background: modelData.composed.background ?? "transparent"
                }
            }
        }
    }
}
