import QtQuick
import Qt.labs.platform as Platform
import VGRPresenterUI

Item {
    id: root

    required property var window        // the ApplicationWindow
    required property var editScreen    // its EditScreen (owns the show session)

    readonly property var values: SettingsService.values
    readonly property var session: root.editScreen.session

    // An explicit Quit (the tray menu): the window closes for real instead of hiding to the tray.
    property bool quitting: false
    // The app has finished starting; from here the screen and show you are on are remembered.
    property bool started: false
    // A recovery copy of the open show was written this run, so it is ours to clear once the show is saved.
    property bool recoveryWritten: false
    property int _recoveryToken: 0
    property var pendingRecoveryOffer: null

    // ---- start-up ----------------------------------------------------------------------------------------------

    Component.onCompleted: {
        NotificationCenter.registerAction("recovery.open", function() { root.openOfferedRecovery() })
        NotificationCenter.registerAction("buses.undoRemove", function() { BusListModel.restoreRemovedBus() })
        // The media notice sends the operator straight to the board that fixes it.
        NotificationCenter.registerAction("routing.open", function() { root.window.openSettings("routing") })
        // The bus-monitor notices that name a source to route (Media · Buses) open Settings · Audio & Video.
        NotificationCenter.registerAction("av.open", function() { root.window.openSettings("av") })
        SettingsService.whenReady(function() { startTimer.start() })
        SpeakerService.watchForFeedback()
    }

    // ---- "take me to that page" ----------------------------------------------------------------------------------
    // A control deep inside a screen (a monitor tile's menu) asks for a settings page over the bus, so no screen in
    // between has to pass the request along.
    Connections {
        target: EventBus
        function onEventPosted(topic, payload) {
            if (String(topic) !== "ui.navigate" || !payload)
                return
            if (payload.styleId !== undefined)
                root.window.openStyleEditor(String(payload.styleId))
            else if (payload.outputRow !== undefined)
                root.window.openOutputSettings(Number(payload.outputRow))
            else
                root.window.openSettings(String(payload.section))
        }
    }

    // ---- the media file Undo's one click ---------------------------------------------------------
    Connections {
        target: EventBus
        function onEventPosted(topic, payload) {
            void topic
            const action = payload ? payload.action : null
            if (!action || typeof action !== "object" || !action.id || action.token === undefined)
                return
            const token = String(action.token)
            const id = String(action.id)
            NotificationCenter.registerAction(id, function() {
                MediaLibraryService.undoRemove(token)
                NotificationCenter.unregisterAction(id)
            })
        }
    }

    // ---- the media on air with nowhere to go ---------------------------------------------------
    // WHAT LETS THE MEDIA REACH AN OUTPUT DEPENDS ON THE OUTPUT'S CATEGORY. A display sink (a physical
    // or network output) draws its picture from a BUS, so it needs a bus wired into it in Settings ·
    // Audio & Video AND its own MEDIA switch on (Settings · Routing). A REC / STREAM row and a screen
    // mirror take the composed picture themselves: they need only the MEDIA switch, and no bus has to
    // be added for them in Audio & Video. When that is missing the screen stays black and nothing says
    // why — so the take says it, names those outputs, and offers the page that fixes it.
    //
    // THE GATE IS ENFORCED, NOT MERELY ANNOUNCED. Every monitor surface asks
    // RoutingService.mediaRouteState before it draws the file (see LiveMediaSurface), so an output
    // whose route is not connected shows no media at all — this notice is then the explanation of a
    // black tile, never a comment on a picture that was showing anyway.
    //
    // And it does not fire only on the take: the board can be changed UNDER a file that is already
    // playing (a bus unplugged, an output's Media switch flipped) — the moment silence is most
    // confusing — so every routing edit re-checks, and the key carries each output's state, so the
    // same board only speaks again when something really changed.
    property string mediaRoutingKey: ""
    // The route is CONFIGURATION (a bus plus the Media layer), not a measurement, so the check runs the
    // moment the take changes — nothing to settle, and nothing that can start playing unchecked.
    Connections {
        target: LiveOutputService
        function onMediaChanged() { root.checkMediaRouting() }
        // REFUSED BEFORE IT STARTED (LiveOutputService::takeMedia): nothing decodes, nothing plays —
        // this is the whole explanation the operator gets, in the same words a black tile would use.
        function onMediaTakeBlocked(path, name) {
            const blocked = root.mediaUnroutedOutputs()
            if (blocked.length === 0)
                return
            root.mediaRoutingKey = ""
            root.notifyMediaUnrouted(blocked, false)
        }
    }
    Connections {
        target: RoutingService
        function onRoutingChanged() { root.checkMediaRouting() }
    }
    Connections {
        target: OutputListModel
        function onOutputRosterChanged() { root.checkMediaRouting() }
    }
    // WHICH ENABLED VIDEO OUTPUTS CANNOT RECEIVE the media layer, and in what state: the one source of
    // both the notice's words and the refusal's explanation, so they can never disagree.
    function mediaUnroutedOutputs() {
        const rows = RoutingService.rows
        const out = []
        for (let i = 0; i < rows.length; ++i) {
            const row = rows[i]
            if (!row || row.acceptsVideo !== true || row.enabled !== true)
                continue
            // ONE RULE, ONE PLACE. RoutingService.mediaRouteState is what the monitor surfaces GATE
            // on: if it reports a route missing, that output is drawing nothing.
            const state = String(RoutingService.mediaRouteState(Number(row.row)))
            if (state === "ok")
                continue
            const name = String(row.name || "")
            if (name === "")
                continue
            // The state is part of the key: unplugging the bus (or flipping Media off) on an output
            // already named here is a NEW thing to say, so the operator hears that too.
            out.push({ name: name, state: state })
        }
        return out
    }
    function notifyMediaUnrouted(blocked, onAir) {
        const names = blocked.map((b) => b.name)
        const states = blocked.map((b) => b.name + "+" + b.state)
        // WHAT IS MISSING IS ALWAYS THE SAME THING: that output's own Media layer — its M switch on the
        // board. A bus is not part of this rule (a bus needs a source AND the media layer; an output
        // needs only the media layer), so the notice never sends anyone to Audio & Video for it.
        const reason = qsTr("its Media layer has to be on (Settings · Routing) before the picture can be pushed there")
        const sentence = onAir
            ? qsTr("The media on air cannot reach %1 — %2.")
            : qsTr("This file cannot be put on air: it cannot reach %1 — %2.")
        EventBus.notify(sentence.arg(names.map((n) => "\u201C" + n + "\u201D").join(qsTr(", ")))
                            .arg(reason),
                        "warning", qsTr("Media not routed"), "routing.media.unrouted",
                        names,
                        { id: "routing.open", label: qsTr("Open Routing") })
        EngineBridge.log("warning", "Routing",
                         qsTr("Media on air cannot reach: ") + names.join(", "))
    }
    function checkMediaRouting() {
        // Audio has its own routes; the picture is what this notice is about.
        if (!LiveOutputService.mediaOnAir || LiveOutputService.mediaIsAudio) {
            root.mediaRoutingKey = ""
            return
        }
        const blocked = root.mediaUnroutedOutputs()
        if (blocked.length === 0) {
            root.mediaRoutingKey = ""     // everything can receive it now (or nothing is playing)
            return
        }
        const key = String(LiveOutputService.mediaPath) + "\u001f"
                    + blocked.map((b) => b.name + "+" + b.state).join("\u001f")
        if (key === root.mediaRoutingKey)
            return
        root.mediaRoutingKey = key
        root.notifyMediaUnrouted(blocked, true)
        // A BOARD CHANGED UNDER A PLAYING FILE: when the last receiving output is unplugged mid-play the
        // push is stopped here. (A take with nowhere to go never starts — LiveOutputService refuses it
        // and answers with mediaTakeBlocked, below.)
        if (!RoutingService.mediaCanReachAnyOutput())
            LiveOutputService.clearMedia()
    }

    // ---- a source's sound that nobody will hear -----------------------------------------------------------------
    // THE BUS OWNS ITS SOURCES, AND A BUS PLAYS ONLY WHERE IT IS ROUTED — by its kind: an audio / both bus by its
    // sound wire to an output (or the Speakers), a video bus by its picture wire (the engine's SoundTargetsOf). So a
    // microphone, a media file or an NDI feed routed only to buses that go nowhere is silent, with nothing on screen
    // saying why. Two shapes, both with a button to the board that fixes them:
    //   • NOWHERE — the bus reaches no output at all: told once per (bus, its sources), when a route change makes it
    //     so (what was already so when the app started is not announced: the board shows it);
    //   • HALF ROUTED, WHILE IN USE — a BOTH bus whose picture is on an output but whose sound goes nowhere (a
    //     camera with sound showing silent), or whose sound plays but whose picture is shown nowhere: told at once
    //     and AGAIN EVERY MINUTE for as long as it stays like that, because it is happening on air right now.
    property var unheardBusKeys: ({})
    property bool unheardSeeded: false
    property var halfRouted: []      // the HALF ROUTED notices still true, repeated by halfRoutedReminder
    Timer {
        id: halfRoutedReminder
        interval: 60000
        repeat: true
        running: root.halfRouted.length > 0
        onTriggered: {
            root.checkUnheardSources()          // still so? (a board change may have fixed it in between)
            for (const n of root.halfRouted)
                root.notifyRouting(n)
        }
    }
    onStartedChanged: if (root.started) unheardCheck.restart()
    Connections {
        target: RoutingService
        function onRoutingChanged() { unheardCheck.restart() }
    }
    Connections {
        target: BusListModel
        function onDataChanged() { unheardCheck.restart() }
        function onRowsRemoved() { unheardCheck.restart() }
    }
    Timer {
        id: unheardCheck
        interval: 600        // one look after a burst of route edits, not one per wire
        onTriggered: root.checkUnheardSources()
    }
    // The outputs (names) a bus reaches by one kind of wire.
    function outputsWiredTo(busRow, type) {
        const out = []
        const rows = RoutingService.rows
        for (let i = 0; i < rows.length; ++i) {
            const o = rows[i]
            if (!o || o.enabled === false)
                continue
            for (const w of (type === "video" ? (o.videoBuses || []) : (o.audioBuses || [])))
                if (Number(w) === busRow) { out.push(String(o.name || "")); break }
        }
        return out
    }
    function quoted(names) {
        return names.map((n) => "“" + n + "”").join(qsTr(", "))
    }
    // What is wrong on the board now: [{ key, repeat, title, message, crux }].
    function routingProblems() {
        const found = []
        for (let b = 0; b < BusListModel.rowCount(); ++b) {
            const bus = BusListModel.getBus(b)
            if (!bus)
                continue
            const type = String(bus.type || "audio")
            const busName = String(bus.name || "")
            const sound = []        // what on this bus makes a sound
            const picture = []      // what on this bus makes a picture
            for (const r of (bus.routedAudioInputs || [])) {
                const a = AudioInputListModel.getInput(r)
                if (a && String(a.name || "") !== "")
                    sound.push(String(a.name))
            }
            for (const r of (bus.routedVideoSources || [])) {
                const v = VideoSourceListModel.getSource(r)
                if (!v || String(v.name || "") === "")
                    continue
                picture.push(String(v.name))
                if (v.kind === "media" || v.kind === "ndi")
                    sound.push(String(v.name))
            }
            const pictureTo = root.outputsWiredTo(b, "video")
            const soundTo = type === "video" ? pictureTo : root.outputsWiredTo(b, "audio")
            const id = String(bus.id)
            if (type === "both" && sound.length > 0 && pictureTo.length > 0 && soundTo.length === 0) {
                found.push({ key: id + "\u001fhalf-sound\u001f" + sound.slice().sort().join("\u001f"), repeat: true,
                             title: qsTr("Picture without sound"),
                             message: qsTr("%1 is showing on %2 through “%3”, but its sound is not heard: that bus's sound is not connected to any output or the Speakers. Connect it in Settings · Routing.")
                                          .arg(root.quoted(sound)).arg(root.quoted(pictureTo)).arg(busName),
                             crux: sound.concat([busName]) })
            } else if (type === "both" && picture.length > 0 && soundTo.length > 0 && pictureTo.length === 0) {
                found.push({ key: id + "\u001fhalf-picture\u001f" + picture.slice().sort().join("\u001f"), repeat: true,
                             title: qsTr("Sound without picture"),
                             message: qsTr("“%1” is heard on %2, but its picture (%3) is not shown on any output. Send the bus's picture to an output in Settings · Routing.")
                                          .arg(busName).arg(root.quoted(soundTo)).arg(root.quoted(picture)),
                             crux: picture.concat([busName]) })
            } else if (sound.length > 0 && soundTo.length === 0) {
                const how = type === "video"
                    ? qsTr("Send that bus's picture to an output in Settings · Routing and its sound goes with it.")
                    : qsTr("Connect that bus to an output or the Speakers in Settings · Routing to hear it.")
                found.push({ key: id + "\u001fnowhere\u001f" + sound.slice().sort().join("\u001f"), repeat: false,
                             title: qsTr("Sound not reaching an output"),
                             message: qsTr("%1 will not be heard: it is on “%2”, and that bus is not connected to any output. %3")
                                          .arg(root.quoted(sound)).arg(busName).arg(how),
                             crux: sound.concat([busName]) })
            }
        }
        return found
    }
    function notifyRouting(n) {
        console.log("[ROUTINGNOTICE] " + n.title + " | " + n.message)
        EventBus.notify(n.message, "warning", n.title, "routing.bus.unheard", n.crux,
                        { id: "routing.open", label: qsTr("Open Routing") })
    }
    function checkUnheardSources() {
        // The board at start-up is the operator's own: the first look after start only takes note of it.
        if (!root.started)
            return
        const problems = root.routingProblems()
        const now = ({})
        const half = []
        for (const n of problems) {
            now[n.key] = true
            if (n.repeat)
                half.push(n)
            if (root.unheardSeeded && !root.unheardBusKeys[n.key])
                root.notifyRouting(n)
        }
        root.unheardBusKeys = now
        root.unheardSeeded = true
        root.halfRouted = half         // the minute reminder runs while this is not empty
    }

    // A LIVE CAMERA / SCREEN / NDI THAT NO OUTPUT WILL SHOW. An input held by a bus is drawn only on the outputs
    // that bus is wired to (OutputListModel::videoInputAllowed), so a take from a bus with no wire lights the card
    // and leaves every tile empty. Said with the button to the board: when such a source goes on air, on every GO LIVE,
    // and on every click on its bus. Otherwise once per (source, what is missing) — the input changes with every frame.
    property string inputUnshownKey: ""
    Connections {
        target: LiveOutputService
        // Not restart(): a running capture moves the input many times a second, and the check would never fire.
        function onInputChanged() { if (!inputUnshownCheck.running) inputUnshownCheck.start() }
        function onGoLivePressed() {
            root.inputUnshownKey = ""
            inputUnshownCheck.restart()
        }
    }
    property int pressedBusId: -1
    Connections {
        target: EventBus
        function onEventPosted(topic, payload) {
            if (topic !== "ui.bus.pressed")
                return
            root.pressedBusId = Number(payload.id)
            busPressCheck.restart()      // a double-click is two presses: answer once, after it
        }
    }
    Timer {
        id: busPressCheck
        interval: 450
        onTriggered: {
            for (let b = 0; b < BusListModel.rowCount(); ++b) {
                const bus = BusListModel.getBus(b)
                if (Number(bus.id) !== root.pressedBusId)
                    continue
                const row = SourceHealth.videoRow(bus)
                const v = row >= 0 ? VideoSourceListModel.getSource(row) : null
                if (!v || String(v.kind) === "media")
                    return
                const problem = root.inputUnshownProblem(String(v.sublabel || ""))
                if (problem)
                    root.sayInputUnshown(problem)
                return
            }
        }
    }
    Timer {
        id: inputUnshownCheck
        interval: 400        // a take moves the input more than once on its way up
        onTriggered: root.checkInputShown()
    }
    function inputUnshownProblem(label) {
        if (label === "")
            return null
        let sourceName = ""
        const holding = []
        for (let b = 0; b < BusListModel.rowCount(); ++b) {
            const bus = BusListModel.getBus(b)
            if (!bus)
                continue
            for (const r of (bus.routedVideoSources || [])) {
                const v = VideoSourceListModel.getSource(r)
                if (!v || String(v.sublabel || "") !== label)
                    continue
                sourceName = String(v.name || label)
                holding.push({ row: b, bus: bus })
                break
            }
        }
        if (holding.length === 0)
            return null                  // no bus holds it: it is drawn everywhere
        for (const h of holding)
            if (root.outputsWiredTo(h.row, "video").length > 0)
                return null              // at least one output shows it
        const placed = holding.filter((h) => h.bus.onBoard === true)
        const bus = (placed.length > 0 ? placed[0] : holding[0]).bus
        const busName = String(bus.name || "")
        // On air, the tiles already offer the button; before that it takes the double-click to get there.
        const lead = LiveOutputService.inputLabel === label
            ? qsTr("“%1” is live, but no output is showing it. Press Show it here on the output you want,")
            : qsTr("“%1” isn’t connected to any output yet. Double-click it and press Show it here on the output you want,")
        const rest = placed.length > 0
            ? qsTr("or connect its bus “%2” in Settings · Routing.")
            : qsTr("or add its bus “%2” to Settings · Routing and connect it there.")
        let message = (lead + " " + rest).arg(sourceName).arg(busName)
        if (String(bus.type || "") === "both")
            message += " " + qsTr("It carries sound too, so connect the bus's sound to hear it.")
        return { key: label + "\u001f" + bus.id + "\u001f" + (placed.length > 0 ? "wire" : "add"),
                 message: message, crux: [sourceName, busName] }
    }
    function checkInputShown() {
        const problem = root.inputUnshownProblem(String(LiveOutputService.inputLabel || ""))
        if (!problem) {
            root.inputUnshownKey = ""
            return
        }
        if (problem.key === root.inputUnshownKey)
            return
        root.inputUnshownKey = problem.key
        root.sayInputUnshown(problem)
    }
    function sayInputUnshown(problem) {
        // One of these at a time: what an earlier click said is out of date.
        for (const e of NotificationCenter.items.filter((n) => n.topic === "routing.input.unshown"))
            NotificationCenter.dismiss(e.id)
        console.log("[ROUTINGNOTICE] " + problem.message)
        EventBus.notify(problem.message, "warning", qsTr("Not on any output"), "routing.input.unshown",
                        problem.crux, { id: "routing.open", label: qsTr("Open Routing") })
    }

    // Media sound follows the existing audio-bus wires. The picture can be
    // routed to a monitor while its audio bus is not connected to Speakers;
    // in that case LiveOutputService keeps the file audio muted and this gives
    // the operator the exact connection to make.
    property string mediaAudioRoutingKey: ""
    Connections {
        target: LiveOutputService
        function onMediaChanged() { root.checkMediaAudioRouting() }
    }
    Connections {
        target: RoutingService
        function onRoutingChanged() { root.checkMediaAudioRouting() }
    }
    function checkMediaAudioRouting() {
        if (!LiveOutputService.mediaOnAir || !RoutingService.hasEnabledVideoOutput()) {
            root.mediaAudioRoutingKey = ""
            return
        }
        const ext = String(LiveOutputService.mediaPath || "").split(/[?#]/)[0].split(".").pop().toLowerCase()
        const audio = ["mp3", "wav", "wave", "flac", "aac", "m4a", "m4b", "ogg", "oga", "opus",
                       "wma", "aif", "aiff", "aifc", "mka", "amr", "ac3", "weba"]
        const video = ["mp4", "mov", "mkv", "avi", "webm", "m4v", "wmv"]
        if (!audio.includes(ext) && !video.includes(ext)) {
            root.mediaAudioRoutingKey = ""
            return
        }
        if (RoutingService.mediaAudioRoutedToSpeakers()) {
            root.mediaAudioRoutingKey = ""
            return
        }
        // The Media card has its own sound wires (like a bus): the file is heard on the Speakers only when the
        // card is wired to them.
        const key = String(LiveOutputService.mediaPath)
        if (key === root.mediaAudioRoutingKey)
            return
        root.mediaAudioRoutingKey = key
        EventBus.notify(qsTr("This media is not heard on the Speakers: the “Media” card's sound is not wired to them. Wire it in Settings · Routing if you want to hear it here."),
                        "info", qsTr("Media audio not routed"), "routing.media.audio.unrouted",
                        [qsTr("Media")], { id: "routing.open", label: qsTr("Open Routing") })
    }

    Timer {
        id: startTimer
        interval: 700       // the screens are up (the STORE is what we wait for)
        onTriggered: root.start()
    }

    function start() {
        if (root.started)
            return          // never run twice (a late store load must not re-open a show)
        const lastShow = String(root.values["session.lastShowPath"] ?? "")
        const lastView = String(root.values["session.lastView"] ?? "")

        if (root.values["preferences.startMinimized"] === true)
            root.window.showMinimized()

        SettingsService.requestPendingRecovery()

        const restoring = root.values["preferences.restoreLastSession"] === true
        const wantsShow = root.values["startup.openLastProject"] === true || (restoring && lastView === "edit")
        const design = restoring && lastView === "edit" ? root.designToRestore() : null
        if (design !== null && root.editScreen.openDesign(design.kind, design.id)) {
            root.window.currentView = "edit"
        } else if (wantsShow && SettingsService.fileExists(lastShow)) {
            root.editScreen.openShowPath(lastShow)
            root.window.currentView = restoring && lastView !== "" ? lastView : "edit"
        } else if (restoring && (lastView === "show" || lastView === "edit" && ShowService.hasShow)) {
            root.window.currentView = lastView
        }
        if (restoring) {
            const section = String(root.values["session.lastSettingsSection"] ?? "")
            if (section !== "") {
                root.window.openSettings(section)
                EngineBridge.log("info", "Navigation", "Resumed Settings \u00b7 " + section)
            }
        }
        root.started = true
    }

    function designToRestore() {
        const saved = String(root.values["session.lastDesign"] ?? "")
        const cut = saved.indexOf(":")
        if (cut <= 0 || cut === saved.length - 1)
            return null
        return { kind: saved.slice(0, cut), id: saved.slice(cut + 1) }
    }

    function offerRecovery(waiting) {
        root.pendingRecoveryOffer = waiting
        const target = qsTr("%1 (recovered)").arg(waiting.showName)
        EventBus.notify(qsTr("The app closed unexpectedly. Your unsaved changes to “%1” were written aside as “%2” — open them?")
                            .arg(waiting.showName).arg(target),
                        "error", qsTr("Crash recovery"), "settings.recovery.available",
                        [waiting.showName, target],
                        { id: "recovery.open", label: qsTr("Open recovered show") })
        EngineBridge.log("error", "Crash recovery",
                         qsTr("Offered the unsaved changes to \"%1\" as \"%2\" (not opened — one click on the notice opens it)")
                             .arg(waiting.showName).arg(target))
    }

    property string recoveryTarget: ""
    function openOfferedRecovery() {
        const waiting = root.pendingRecoveryOffer
        if (waiting === null)
            return false
        const target = ShowService.newLibraryShowPath("", qsTr("%1 (recovered)").arg(waiting.showName))
        if (target === "") {
            EventBus.notify(qsTr("The recovered copy of “%1” could not be opened any more.")
                                .arg(waiting.showName),
                            "error", qsTr("Crash recovery"), "settings.recovery.failed")
            return false
        }
        root.recoveryTarget = target
        SettingsService.restoreRecovery(target)
        return true
    }

    // The engine's answers, off the interface thread.
    Connections {
        target: SettingsService
        // What a previous run left behind. `path` is undefined for a clean exit.
        function onPendingRecoveryReady(info) {
            if (info.path === undefined)
                return
            if (root.values["backups.crashRecovery"] === true)
                root.offerRecovery(info)
            else
                SettingsService.clearRecovery()
        }
        // A recovery copy landed (or was refused): open what was asked for.
        function onRestoreFinished(ok, what) {
            if (root.recoveryTarget === "" || what !== root.recoveryTarget)
                return
            const target = root.recoveryTarget
            root.recoveryTarget = ""
            const waiting = root.pendingRecoveryOffer
            const showName = waiting === null ? "" : String(waiting.showName)
            if (!ok) {
                EventBus.notify(qsTr("The recovered copy of “%1” could not be opened any more.").arg(showName),
                                "error", qsTr("Crash recovery"), "settings.recovery.failed")
                return
            }
            const label = qsTr("%1 (recovered)").arg(showName)
            root.pendingRecoveryOffer = null
            root.editScreen.openShowPath(target)
            root.window.currentView = "edit"
            EngineBridge.log("info", "Crash recovery",
                             qsTr("Opened the recovered copy as \"%1\"").arg(label))
            EventBus.notify(qsTr("“%1” was opened as “%2” — the recovered copy.")
                                .arg(showName).arg(label),
                            "success", qsTr("Recovered"), "settings.recovery.restored")
        }
    }

    // ---- remembering where you were ----------------------------------------------------------------------------

    Connections {
        target: root.window
        function onCurrentViewChanged() {
            if (root.started && root.window.currentView !== String(root.values["session.lastView"]))
                SettingsService.setValue("session.lastView", root.window.currentView)
        }
    }
    Connections {
        target: root.session
        function onDesignModeChanged() { root.rememberDesign() }
        function onDesignIdChanged() { root.rememberDesign() }
    }
    function rememberDesign() {
        if (!root.started)
            return
        const at = root.session.designMode
                   ? root.session.designKind + ":" + root.session.designId : ""
        if (at !== String(root.values["session.lastDesign"] ?? ""))
            SettingsService.setValue("session.lastDesign", at)
    }
    Connections {
        target: ShowService
        function onDocumentJobFinished(token, kind, ok) {
            if (kind !== "saveCopy" || token !== root._recoveryToken)
                return
            root._recoveryToken = 0
            if (!ok)
                return
            SettingsService.noteRecovery(ShowService.showName, ShowService.showPath)
            root.recoveryWritten = true
        }
        function onShowChanged() {
            if (root.started && ShowService.showPath !== "" && ShowService.showPath !== String(root.values["session.lastShowPath"]))
                SettingsService.setValue("session.lastShowPath", ShowService.showPath)
            // Saved (or nothing to save): a recovery copy this run wrote is stale now.
            if (root.recoveryWritten && ShowService.hasShow && !ShowService.showDirty) {
                SettingsService.clearRecovery()
                root.recoveryWritten = false
            }
        }
    }

    // ---- autosave ------------------------------------------------------------------------------------------------

    // AUTOSAVE ON = every edit is kept. A show is written a few seconds after an edit settles, again on the
    // "Autosave every" interval (a safety net), and the moment the Edit screen is left — only when it changed.
    // It never asks where to put one: a new show goes to the library in its category (see autosaveNow).
    readonly property bool autosaveOn: root.values["startup.autosave"] === true
    // A NEW show (no file yet) is written the first time it has something on it — into the category it was
    // made for (New dynamic show -> Dynamic shows), numbered when the name is taken; an empty one never is.
    property bool autosaveInFlight: false
    function autosaveNow() {
        if (!root.autosaveOn || !ShowService.hasShow || root.session.designMode || !ShowService.showDirty)
            return
        if (ShowService.showPath === "") {
            if (root.autosaveInFlight || root.session.showIsEmpty())
                return
            root.autosaveInFlight = true
            root.session.saveQuietly(function (ok) {
                root.autosaveInFlight = false
                if (!ok)
                    EventBus.notify(qsTr("The new show could not be saved yet — it will be tried again."),
                                    "warning", qsTr("Autosave"), "autosave.newShow")
                else
                    root.notifyAutosaved()
            })
            return
        }
        root.session.flushAll()
        const token = ShowService.saveCurrentShow("", true)
        if (token > 0)
            root.autosaveTokens = Object.assign({}, root.autosaveTokens, { [token]: true })
    }
    // EVERY AUTOSAVE SAYS SO — a short notice naming the show, once the file is written. One notice key, so a run of
    // autosaves replaces the notice instead of stacking them; a failed one says so as a warning.
    property var autosaveTokens: ({})
    function notifyAutosaved() {
        const name = ShowService.showName !== "" ? ShowService.showName : qsTr("The show")
        EventBus.notify(qsTr("“%1” autosaved.").arg(name), "success", qsTr("Autosave"), "autosave.done")
    }
    Connections {
        target: ShowService
        function onDocumentJobFinished(token, kind, ok, error) {
            if (root.autosaveTokens[token] !== true)
                return
            const rest = Object.assign({}, root.autosaveTokens)
            delete rest[token]
            root.autosaveTokens = rest
            if (ok)
                root.notifyAutosaved()
            else
                EventBus.notify(qsTr("Autosave failed: %1").arg(String(error)), "warning", qsTr("Autosave"), "autosave.done")
        }
    }
    Timer {
        interval: Math.max(10, Number(root.values["startup.autosaveSeconds"] ?? 60)) * 1000
        repeat: true
        running: root.autosaveOn && ShowService.hasShow && !root.session.designMode
        onTriggered: root.autosaveNow()
    }
    // A few seconds after an edit marks the show changed.
    Timer {
        id: idleAutosave
        interval: 3000
        onTriggered: root.autosaveNow()
    }
    Connections {
        target: ShowService
        function onShowChanged() {
            if (root.autosaveOn && ShowService.showDirty)
                idleAutosave.restart()
        }
    }
    // Leaving the Edit screen (Back, or another tab) writes what is pending.
    Connections {
        target: root.window
        function onCurrentViewChanged() {
            if (root.window.currentView !== "edit")
                root.autosaveNow()
        }
    }

    // ---- automatic backups ---------------------------------------------------------------------------------------

    // True while any of the "back up this too" categories is selected — the
    // timer must run for those even when no show is open.
    readonly property bool backupsAnythingElse: root.values["backups.includeSettings"] === true
                                                || root.values["backups.includeOverlays"] === true
                                                || root.values["backups.includeTemplates"] === true

    Timer {
        interval: Math.max(1, Number(root.values["backups.intervalMinutes"] ?? 30)) * 60 * 1000
        repeat: true
        running: root.values["backups.automatic"] === true
                 && ((ShowService.hasShow && ShowService.showPath !== "") || root.backupsAnythingElse)
        onTriggered: {
            // The saved file as it is on disk; the engine skips a copy identical
            // to the newest one, so an unchanged show adds nothing.
            if (ShowService.showPath !== "")
                SettingsService.backupShow(ShowService.showPath)
            // Then whichever categories the user selected (settings / overlays /
            // templates), each also skipped when unchanged.
            SettingsService.backupCategories()
        }
    }

    // ---- crash recovery ------------------------------------------------------------------------------------------

    Timer {
        interval: 15000
        repeat: true
        running: root.values["backups.crashRecovery"] === true && ShowService.hasShow && ShowService.showDirty && !root.session.designMode
        onTriggered: root.writeRecoveryCopy()
    }

    function writeRecoveryCopy() {
        root.session.flushAll()   // the engine holds what is on the canvas
        // The write is queued (ShowService's document jobs) and its verdict lands
        // in this file's Connections above: the copy is recorded there, not here.
        root._recoveryToken = ShowService.saveShowCopy(SettingsService.recoveryPath())
    }

    // ---- closing ---------------------------------------------------------------------------------------------------

    // Should closing the window hide it to the tray instead of ending the app?
    function hidesToTray() {
        return !root.quitting && root.values["preferences.closeToTray"] === true && Platform.SystemTrayIcon.available
    }

    function cleanExit() {
        ShowService.cancelDocumentJobs(["open", "templateLoad"])
        if (root.pendingRecoveryOffer !== null)
            return
        SettingsService.clearRecovery()
    }

    function quit() {
        root.quitting = true
        root.window.show()
        root.window.raise()
        root.window.requestActivate()
        root.window.close()
    }

    // ---- the system tray -----------------------------------------------------------------------------------------

    Platform.SystemTrayIcon {
        visible: root.values["preferences.closeToTray"] === true && Platform.SystemTrayIcon.available
        icon.source: Qt.resolvedUrl("../assets/tray.png")
        tooltip: qsTr("VGRPresenter")
        onActivated: (reason) => {
            if (reason === Platform.SystemTrayIcon.Trigger || reason === Platform.SystemTrayIcon.DoubleClick) {
                root.window.show()
                root.window.raise()
                root.window.requestActivate()
            }
        }
        menu: Platform.Menu {
            Platform.MenuItem {
                text: qsTr("Show VGRPresenter")
                onTriggered: {
                    root.window.show()
                    root.window.raise()
                    root.window.requestActivate()
                }
            }
            Platform.MenuSeparator {}
            Platform.MenuItem {
                text: qsTr("Quit")
                onTriggered: root.quit()
            }
        }
    }
}
