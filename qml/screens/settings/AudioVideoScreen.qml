import QtQuick
import QtQuick.Shapes
import VGRPresenterUI
import "../../components"

Item {
    id: root

    property int modelsRev: 0
    ModelWatch { model: AudioInputListModel; onTouched: root.modelsRev++ }
    ModelWatch { model: VideoSourceListModel; onTouched: root.modelsRev++ }
    ModelWatch { model: BusListModel; onTouched: root.modelsRev++ }

    // ---- Self-test hook (VGR_SELFTEST scenarios only): mimic the Add
    function selfTestPickVideoSource(label, kind) {
        root.addSourceType = "video"
        root.addSourceKind = kind || "camera"
        root.addSourceSublabel = label
        root.addSourceShown = true
    }

    // ---- Live input metering (the board rows' + dialogs' real VU feed) ----
    readonly property var audioMeterList: EngineBridge.inputLevels
    function meterSnapshotFor(label) {
        const want = label === undefined ? "" : String(label).trim()
        if (want === "")
            return null
        const list = root.audioMeterList
        for (let i = 0; i < list.length; i++) {
            const s = list[i]
            if (String(s.label || "").trim() === want)
                return s
        }
        return null
    }
    // ---- Levels: ONE rule (SoundLevels — the engine's own mix arithmetic), shared with the bus cards and the
    // output tiles. These names stay as the board's vocabulary; none of them computes a level itself.
    function inputChannelLevels(rowIndex, sublabel) {
        return SoundLevels.audioInputLevels(root.audioMeterList, rowIndex)
    }
    function inputMixLevel(rowIndex, sublabel) {
        const channels = root.inputChannelLevels(rowIndex, sublabel)
        return Math.max(channels[0], channels[1])
    }
    // A board row's [L, R]: knobs, matrix and fader applied, as the mix plays it.
    function videoChannelLevels(rowIndex, sublabel, kind, muted, level) {
        return rowIndex >= 0 ? SoundLevels.videoSourceLevels(root.audioMeterList, rowIndex) : [0, 0]
    }
    // A dialog's channel rows: the source's own channels as sent (the form applies its fader and knobs).
    // Camera / screen feeds carry no sound; a muted source meters nothing.
    function videoLiveLevels(sublabel, kind, muted, level) {
        const held = root.meterKind(kind, sublabel)
        if ((held !== "media" && held !== "ndi") || muted)
            return []
        return SoundLevels.rawChannels(root.audioMeterList, sublabel)
    }
    function videoMixLevel(rowIndex, sublabel, kind, muted, level) {
        const channels = root.videoChannelLevels(rowIndex, sublabel, kind, muted, level)
        return Math.max(channels[0], channels[1]) * 100
    }
    // The channel layout a source's OWN tap reports (a mono file really is one
    // strip), with `fallback` while no tap has published yet.
    function meterLayoutFor(sublabel, fallback) {
        const s = root.meterSnapshotFor(sublabel)
        return s && s.layout !== undefined && s.layout !== "" ? s.layout : fallback
    }

    // HOW MANY CHANNELS a source sends, for its meter: what its tap reports, else what the device says it has.
    // 0 = not known yet (a file or feed nothing has been read from).
    function channelsSent(sublabel, deviceFallback) {
        const s = SoundLevels.snapshot(root.audioMeterList, sublabel)
        const tapped = s ? (Number(s.channelCount) || (s.peaks ? s.peaks.length : 0)) : 0
        if (s && s.layout === "mono")
            return 1
        return tapped > 0 ? tapped : deviceFallback
    }

    // MONO OR STEREO, one rule for every card, read from what the source actually sends (its device, or the sound
    // tapped from it). 0 = no data yet, which the meter shows as stereo.
    function inputChannels(row) {
        Deps.on(root.modelsRev)
        const data = AudioInputListModel.getInput(row)
        const sublabel = String(data && data.sublabel || "")
        return sublabel === "" ? 0 : root.channelsSent(sublabel, root.deviceChannels(sublabel))
    }
    function videoChannels(row) {
        Deps.on(root.modelsRev)
        const source = VideoSourceListModel.getSource(row)
        return source ? root.channelsSent(String(source.sublabel || ""), 0) : 0
    }
    // A bus reads from the sources on it: MONO only when every one heard is mono and plays the same on both sides.
    function busChannels(busIndex) {
        Deps.on(root.modelsRev)
        const bus = BusListModel.getBus(busIndex)
        if (!bus)
            return 0
        let heard = false
        let twoSides = BusListModel.channelGain(busIndex, 0) !== BusListModel.channelGain(busIndex, 1)
        const take = (row, video) => {
            const channels = video ? root.videoChannels(row) : root.inputChannels(row)
            if (channels <= 0)
                return
            heard = true
            const send = BusListModel.sourceSend(busIndex, row, video)
            if (channels >= 2 || (send && send.left !== send.right))
                twoSides = true
        }
        for (const r of (bus.routedAudioInputs || []))
            take(r, false)
        for (const r of (bus.routedVideoSources || []))
            take(r, true)
        return !heard ? 0 : twoSides ? 2 : 1
    }

    // What arrives at a bus (the bus strip applies its own fader and mute after this).
    function busChannelLevels(busIndex) {
        return SoundLevels.sourceMix(root.audioMeterList, busIndex)
    }
    function busMixLevel(busIndex) {
        const channels = root.busChannelLevels(busIndex)
        return Math.max(channels[0], channels[1])
    }
    function busChannelOpen(busIndex, channel) {
        if (busIndex < 0) return true
        const b = BusListModel.getBus(busIndex)
        const routed = b.routedAudioInputs
        if (routed.length === 0) return true
        for (const r of routed) {
            const data = AudioInputListModel.getInput(r)
            if (!data || data.muted) continue
            const count = Number(data.channels) > 0 ? Number(data.channels) : 2
            const sourceChannel = count === 1 ? 0 : channel
            if (!Db.isChannelOff(AudioInputListModel.channelGain(r, sourceChannel)))
                return true
        }
        return false
    }
    readonly property var audioMeterSnapshot: {
        if (root.editAudioIndex >= 0 && root.editAudioKind === "device")
            return root.meterSnapshotFor(root.editAudioSublabel)
        if (root.addSourceShown && root.addSourceType === "audio"
            && root.addSourceKind === "device")
            return root.meterSnapshotFor(root.addSourceSublabel)
        return null
    }
    readonly property var audioMeterLevels: {
        const s = root.audioMeterSnapshot
        return s && s.peaks !== undefined ? s.peaks : []
    }
    readonly property string audioMeterLayout: {
        const s = root.audioMeterSnapshot
        return s && s.layout !== undefined ? s.layout : ""
    }

    // ---- "Only while it is actually on screen" ----------------------------
    property var rowsInView: ({})      // "<kind>:<index>" → true while on screen
    property int rowsInViewRev: 0
    function setRowInView(kind, index, on) {
        const key = kind + ":" + index
        if ((root.rowsInView[key] === true) === !!on)
            return
        const next = {}
        for (const k in root.rowsInView)
            next[k] = root.rowsInView[k]
        if (on)
            next[key] = true
        else
            delete next[key]
        root.rowsInView = next
        root.rowsInViewRev++
    }
    function rowInView(kind, index) {
        void root.rowsInViewRev
        return root.rowsInView[kind + ":" + index] === true
    }

    readonly property var audioMeterTargets: {
        void root.modelsRev
        const labels = []
        const add = (value) => {
            const label = value === undefined || value === null ? "" : String(value).trim()
            if (label === "" || labels.indexOf(label) >= 0)
                return
            labels.push(label)
        }
        // A page that is not on screen holds no taps at all (every settings page is built at startup;
        // see RoutingScreen.syncMeters).
        if (!root.visible)
            return labels
        for (let r = 0; r < AudioInputListModel.rowCount(); ++r) {
            // ON SCREEN ONLY (see rowsInView): a row's meter is the reason its
            // device is open, so a row scrolled off the board gives it back.
            if (!root.rowInView("audio", r))
                continue
            const data = AudioInputListModel.getInput(r)
            if (data && data.kind === "device" && !data.muted)
                add(data.sublabel)
        }
        if (root.editAudioIndex >= 0 && root.editAudioKind === "device")
            add(root.editAudioSublabel)
        if (root.addSourceShown && root.addSourceType === "audio"
            && root.addSourceKind === "device")
            add(root.addSourceSublabel)
        // A bus card on screen meters its sources, even ones scrolled out of their own column.
        for (const data of root.busSources("audio"))
            if (data.kind === "device" && !data.muted)
                add(data.sublabel)
        // The source opened on the Edit bus card shows its channels live.
        if (root.busDialogOpen) {
            const picked = root.sourceChannelInfo(busMix.channelSource)
            if (picked && picked.device !== "")
                add(picked.device)
        }
        return labels
    }
    // The sources wired into the sound buses whose cards are on screen ("audio" inputs or "video" sources).
    function busSources(kind) {
        void root.modelsRev
        const out = []
        for (let b = 0; b < BusListModel.rowCount(); ++b) {
            if (!root.rowInView("bus", b))
                continue
            const bus = BusListModel.getBus(b)
            if (!bus)
                continue
            for (const r of ((kind === "audio" ? bus.routedAudioInputs : bus.routedVideoSources) || [])) {
                const data = kind === "audio" ? AudioInputListModel.getInput(r) : VideoSourceListModel.getSource(r)
                if (data)
                    out.push(data)
            }
        }
        return out
    }

    // THE CHANNELS OF ONE SOURCE, for the Edit bus card: the same count, meters and layout its own card shows.
    // null = nothing to set (not in the lists, or a feed that carries no sound).
    property string busRoutingSource: ""
    function sourceChannelInfo(source) {
        void root.modelsRev
        if (!source)
            return null
        const row = MixService.rosterRow(source)
        if (row < 0)
            return null
        const video = String(source).indexOf("vsrc:") === 0
        const data = video ? VideoSourceListModel.getSource(row) : AudioInputListModel.getInput(row)
        if (!data || data.name === undefined)
            return null
        const sublabel = String(data.sublabel ?? "")
        if (video) {
            if (!root.videoKindHasAudio(data.kind))
                return null
            return { name: String(data.name), device: "", count: 2,
                     levels: root.videoLiveLevels(sublabel, data.kind, !!data.muted, 100),
                     layout: root.meterLayoutFor(sublabel, "stereo"), muted: !!data.muted,
                     volume: Number(data.level ?? 100), percent: data.kind === "media" }
        }
        const device = data.kind === "device"
        const tap = device ? root.meterSnapshotFor(sublabel) : null
        const hardware = device ? root.deviceChannels(sublabel) : 0
        return { name: String(data.name), device: device ? sublabel.trim() : "",
                 count: hardware > 0 ? hardware : (Number(data.channels) > 0 ? Number(data.channels) : 2),
                 levels: tap && tap.peaks !== undefined ? tap.peaks : [],
                 layout: tap && tap.layout !== undefined ? tap.layout : "",
                 muted: !!data.muted, volume: Number(data.level ?? 100), percent: false }
    }

    MeterHold {
        id: meterHold
        active: root.visible
        mics: root.audioMeterTargets
        streams: root.videoMeterTargets
    }
    function syncAudioMeters() {
        meterHold.sync()
    }

    // ---- Video/NDI rows' OWN audio (the bridge's STREAM taps) -------------
    readonly property var videoMeterTargets: {
        void root.modelsRev
        const out = []
        const add = (label, kind) => {
            const l = label === undefined || label === null ? "" : String(label).trim()
            if (l === "" || (kind !== "media" && kind !== "ndi"))
                return
            for (let i = 0; i < out.length; ++i)
                if (out[i].label === l) return
            out.push({ label: l, kind: kind })
        }
        if (!root.visible)      // a hidden page holds no stream meters either
            return out
        for (let r = 0; r < VideoSourceListModel.rowCount(); ++r) {
            if (!root.rowInView("video", r))
                continue
            const data = VideoSourceListModel.getSource(r)
            if (data) add(data.sublabel, data.kind)
        }
        for (const data of root.busSources("video"))
            add(data.sublabel, data.kind)
        if (root.editVideoIndex >= 0)
            add(root.editVideoSublabel, root.meterKind(root.editVideoKind, root.editVideoSublabel))
        if (root.addSourceShown && root.addSourceType === "video")
            add(root.addSourceSublabel, root.meterKind(root.addSourceKind, root.addSourceSublabel))
        return out
    }
    function cleanupAudioVideoPreviews() {
        meterHold.release()
        EngineBridge.stopAllVideoPreviews()
    }
    Component.onDestruction: root.cleanupAudioVideoPreviews()

    // ---- Routing matrix modal — shared by the Add + Edit audio dialogs.
    property string routingModalFor: ""   // "add" | "edit"
    RoutingMatrixModal {
        id: routingModal
        z: 30001
        busRev: root.modelsRev
        onApplied: (autoRoute, routes, matrix) => {
            if (root.routingModalFor === "edit" && root.editAudioIndex >= 0) {
                AudioInputListModel.setRoutingAuto(root.editAudioIndex, autoRoute)
                const lists = []
                for (let c = 0; c < root.editAudioEffectiveChannels; c++)
                    lists.push(routes[c] !== undefined ? routes[c] : [])
                AudioInputListModel.setChannelRoutes(root.editAudioIndex, lists)
                AudioInputListModel.setChannelMatrix(root.editAudioIndex, matrix)
            } else if (root.routingModalFor === "busSource") {
                MixService.setChannelMatrix(root.busRoutingSource, matrix)
            } else if (root.routingModalFor === "editVideo" && root.editVideoIndex >= 0) {
                VideoSourceListModel.setChannelMatrix(root.editVideoIndex, matrix)
            } else if (root.routingModalFor === "add") {
                root.addSourceRoutingAuto = autoRoute
                root.addSourceRoutes = routes
                root.addSourceMatrix = matrix
            }
        }
    }

    // A media source IS its file: its name is the file's name until somebody renames it.
    function fileTitleOf(path) {
        if (EngineBridge.isLink(String(path)))
            return EngineBridge.linkTitle(String(path))
        const s = String(path).replace(/\\/g, "/")
        const f = s.substring(s.lastIndexOf("/") + 1)
        const d = f.lastIndexOf(".")
        return d > 0 ? f.substring(0, d) : f
    }
    // ---- LINK sources -----------------------------------------------------------------------------------------------
    // "Link" is a choice in the dialogs; the source itself is a media source whose file is a web address. The ENGINE
    // says what a link holds (EngineBridge.checkLink); this only asks, and takes the operator to the right place.
    function storedKind(kind) { return kind === "link" ? "media" : kind }
    function shownKind(kind, sublabel) {
        return kind === "media" && EngineBridge.isLink(String(sublabel || "")) ? "link" : kind
    }
    // (nothing opens a half-typed address: only a link that has been checked is metered or previewed)
    function meterKind(kind, sublabel) {
        return kind === "link" ? (sublabel === root.linkGood ? "media" : "") : kind
    }
    property string linkGood: ""          // the address the last check could play
    property string linkNote: ""
    property bool linkNoteIsProblem: false
    property int linkToken: 0
    property string linkTarget: ""        // "addAudio" | "addVideo" | "editAudio" | "editVideo"
    function resetLink(known) {
        linkDebounce.stop()
        root.linkToken++
        root.linkGood = known || ""
        root.linkNote = ""
        root.linkNoteIsProblem = false
    }
    function linkSublabel(target) {
        return target === "editAudio" ? root.editAudioSublabel : target === "editVideo" ? root.editVideoSublabel
             : root.addSourceSublabel
    }
    function typeLink(target, text) {
        root.resetLink("")
        root.linkTarget = target
        if (target === "editAudio") root.editAudioSublabel = text
        else if (target === "editVideo") root.editVideoSublabel = text
        else root.addSourceSublabel = text
        if (text.trim() !== "")
            linkDebounce.restart()
    }
    function runLinkCheck() {
        linkDebounce.stop()
        const typed = root.linkSublabel(root.linkTarget).trim()
        if (typed === "")
            return
        root.linkNote = qsTr("Checking the link…")
        root.linkNoteIsProblem = false
        EngineBridge.checkLink(typed, ++root.linkToken)
    }
    // May this dialog be saved with what is in its link box? If not, say why and check.
    function linkReady(target) {
        const value = root.linkSublabel(target)
        if (value !== "" && value === root.linkGood)
            return true
        root.linkTarget = target
        if (value.trim() === "") {
            root.linkNote = qsTr("Paste a link first.")
            root.linkNoteIsProblem = true
        } else if (!linkDebounce.running && root.linkNoteIsProblem) {
            return false    // already said why
        } else {
            root.runLinkCheck()
        }
        return false
    }
    function takeLinkAnswer(type, url, title) {
        const target = root.linkTarget
        if (type === "invalid" || type === "unreadable") {
            root.linkNoteIsProblem = true
            root.linkNote = type === "invalid"
                ? qsTr("That is not a web address. Paste a direct link to a video or sound.")
                : qsTr("The app could not play that address. It needs a direct link to a video or sound file or stream, not a web page.")
            return
        }
        const sound = type === "audio"
        root.linkGood = url
        root.linkNoteIsProblem = false
        root.linkNote = sound ? qsTr("Sound only.") : qsTr("Video.")
        if (target === "editAudio") {
            root.editAudioSublabel = url
        } else if (target === "editVideo") {
            root.editVideoSublabel = url
            if (sound) root.linkNote = qsTr("This link is sound only, so there will be no picture.")
        } else if (target === "addAudio" && sound || target === "addVideo" && !sound) {
            root.addSourceSublabel = url
            if (root.addSourceName === "" || /^New Source \d+$/.test(root.addSourceName))
                root.addSourceName = title
        } else {
            // THE RIGHT PLACE FOR WHAT IT IS: a sound link moves to Add audio source, a video link to Add video source.
            const name = root.addSourceName !== "" ? root.addSourceName : title
            root.openAddSource(sound ? "audio" : "video")
            root.addSourceKind = "link"
            root.addSourceSublabel = url
            root.addSourceName = name
            root.linkGood = url
            root.linkTarget = sound ? "addAudio" : "addVideo"
            root.linkNote = sound ? qsTr("This link is sound only, so it is being added as an audio source.")
                                  : qsTr("This link is a video, so it is being added as a video source.")
        }
        root.syncAudioMeters()
    }
    Timer {
        id: linkDebounce
        interval: 900
        onTriggered: root.runLinkCheck()
    }
    Connections {
        target: EngineBridge
        function onLinkChecked(token, type, url, title) {
            if (token === root.linkToken)
                root.takeLinkAnswer(type, url, title)
        }
    }

    // "Not renamed": empty, the generated "New Source N", or still the previous file's own name.
    function nameIsAutomatic(name, previousPath) {
        const n = String(name || "")
        return n === "" || /^New Source \d+$/.test(n)
               || (String(previousPath || "") !== "" && n === root.fileTitleOf(previousPath))
    }
    function applyVideoPickedFile(target, path) {
        if (target === "editVideo") {
            const prev = root.editVideoSublabel
            root.editVideoSublabel = path
            if (root.editVideoKind === "media" && root.nameIsAutomatic(root.editVideoName, prev))
                root.editVideoName = root.fileTitleOf(path)
        } else if (target === "addSourceVideo") {
            const prev = root.addSourceSublabel
            root.addSourceSublabel = path
            if (root.addSourceKind === "media" && root.nameIsAutomatic(root.addSourceName, prev))
                root.addSourceName = root.fileTitleOf(path)
        }
    }

    // ---- Media Library picker — shared by all four Source "Browse..."
    property string mediaPickTarget: ""   // "" | "editAudio" | "addSourceAudio" | "editVideo" | "addSourceVideo"
    MediaSourceModal {
        id: settingsMediaPicker
        z: 30001
        open: root.mediaPickTarget !== ""
        fixedKind: root.mediaPickTarget === "editVideo" || root.mediaPickTarget === "addSourceVideo"
                   ? "video" : "audio"
        onApplied: (item) => {
            const path = item.path !== undefined ? item.path : item.name
            if (root.mediaPickTarget === "editAudio") root.editAudioSublabel = path
            else if (root.mediaPickTarget === "addSourceAudio") root.addSourceSublabel = path
            else if (root.mediaPickTarget === "editVideo" || root.mediaPickTarget === "addSourceVideo")
                root.applyVideoPickedFile(root.mediaPickTarget, path)
            root.mediaPickTarget = ""
        }
        onCancelled: root.mediaPickTarget = ""
        // "Browse this PC..." — the Media Library only covers indexed
        // folders; a file that isn't in it yet still needs a way in.
        onBrowseRequested: {
            const isVideo = root.mediaPickTarget === "editVideo" || root.mediaPickTarget === "addSourceVideo"
            const file = isVideo ? VideoSourceListModel.pickVideoFile() : AudioInputListModel.pickAudioFile()
            if (file !== "") {
                if (root.mediaPickTarget === "editAudio") root.editAudioSublabel = file
                else if (root.mediaPickTarget === "addSourceAudio") root.addSourceSublabel = file
                else if (root.mediaPickTarget === "editVideo" || root.mediaPickTarget === "addSourceVideo")
                    root.applyVideoPickedFile(root.mediaPickTarget, file)
            }
            root.mediaPickTarget = ""
        }
    }

    // ---- Edit Audio Input dialog ----
    property int editAudioIndex: -1
    property string editAudioName: ""
    property string editAudioKind: "device"
    property string editAudioSublabel: ""
    property var editAudioSublabelByKind: ({})
    property real editAudioLevel: 75
    property bool editAudioMuted: false
    // Pro-audio form state — Delay / Channels (the reference mock's rows),
    // persisted on the model like level/muted.
    property int editAudioDelayMs: 0
    property int editAudioChannels: 2
    property var editAudioGains: []   // per-channel faders, live from the model
    readonly property int editAudioEffectiveChannels: {
        const n = root.editAudioKind === "device" ? root.deviceChannels(root.editAudioSublabel) : 0
        return n > 0 ? n : root.editAudioChannels
    }
    // Which rack chip is open in the effects editor.
    property string editAudioSelectedEffect: ""
    readonly property var editAudioEffects: {
        root.modelsRev
        return root.editAudioIndex < 0 ? [] : AudioInputListModel.getInput(root.editAudioIndex).effects
    }

    function rememberEditAudioGain(channel, gain) {
        if (root.editAudioIndex < 0)
            return
        const next = root.editAudioGains.slice()
        while (next.length <= channel)
            next.push(1.0)
        next[channel] = gain
        root.editAudioGains = next
    }

    function openEditAudio(index) {
        const data = AudioInputListModel.getInput(index)
        root.editAudioIndex = index
        root.editAudioName = data.name
        root.editAudioKind = root.shownKind(data.kind, data.sublabel)
        root.editAudioSublabel = data.sublabel
        root.resetLink(root.editAudioKind === "link" ? data.sublabel : "")
        // Fresh buffer per row — a previous row's remembered picks must
        // never leak into this one.
        root.editAudioSublabelByKind = ({})
        root.editAudioLevel = data.level
        root.editAudioMuted = data.muted
        root.editAudioDelayMs = data.delayMs !== undefined ? data.delayMs : 0
        root.editAudioChannels = data.channels !== undefined ? data.channels : 2
        root.editAudioGains = data.channelGains !== undefined ? data.channelGains : []
        root.editAudioSelectedEffect = ""
        root.syncAudioMeters()
    }
    function saveEditAudio() {
        if (root.editAudioIndex < 0)
            return
        if (root.editAudioKind === "link" && !root.linkReady("editAudio"))
            return
        AudioInputListModel.renameInput(root.editAudioIndex, root.editAudioName)
        AudioInputListModel.setKind(root.editAudioIndex, root.storedKind(root.editAudioKind))
        AudioInputListModel.setSublabel(root.editAudioIndex, root.editAudioSublabel)
        AudioInputListModel.setLevel(root.editAudioIndex, root.editAudioLevel)
        AudioInputListModel.setMuted(root.editAudioIndex, root.editAudioMuted)
        AudioInputListModel.setDelayMs(root.editAudioIndex, root.editAudioDelayMs)
        AudioInputListModel.setChannels(root.editAudioIndex, root.editAudioChannels)
        root.editAudioIndex = -1
        // Dialog closed — release the dialog's tap (the board rows' taps stay;
        // they live with the screen, not the dialog).
        root.syncAudioMeters()
    }

    // ---- Add Source dialog ----
    property bool addSourceShown: false
    property string addSourceType: "audio"
    property string addSourceName: ""
    property string addSourceKind: "device"
    property string addSourceSublabel: ""
    // Per-kind memory for the Source field — see editAudioSublabelByKind.
    property var addSourceSublabelByKind: ({})
    property string addSourceVideoMode: ""   // video rows' capture mode
    property real addSourceLevel: 75
    property bool addSourceMuted: false
    // Pro-audio form state — Delay / Channels, written through the setters
    // after addInput() like every other collected value.
    property int addSourceDelayMs: 0
    property int addSourceChannels: 2
    property var addSourceGains: []   // buffered per-channel faders (unity default)
    property var addSourceTrims: []
    // copy-on-write, like every other buffered list here: re-assignment is what
    // re-fires the form's readings.
    function rememberAddSourceTrim(i, g) {
        const v = Math.max(0, Math.min(1, g))
        const next = root.addSourceTrims.slice()
        while (next.length <= i)
            next.push(0.0)
        if (next[i] === v)
            return
        next[i] = v
        root.addSourceTrims = next
    }
    // Same engine-truth precedence as the Edit dialog (see there).
    readonly property int addSourceEffectiveChannels: {
        const n = root.addSourceKind === "device" ? root.deviceChannels(root.addSourceSublabel) : 0
        return n > 0 ? n : root.addSourceChannels
    }
    // Buffered routing-matrix state (the Routing… modal writes here; no
    // row exists until submit) — { channelIndex: [busIndex, ...] }.
    property bool addSourceRoutingAuto: false
    property var addSourceRoutes: ({})
    property int addSourceMatrix: -1   // the Routing… channel matrix (-1 = default)
    property var addSourceEffects: []
    property string addSourceSelectedEffect: ""

    readonly property var audioKinds: [
        { key: "device", label: qsTr("Device") },
        { key: "media", label: qsTr("Media") },
        { key: "link", label: qsTr("Link") },
        { key: "ndi", label: qsTr("NDI") }
    ]

    readonly property var engineAudioDevices: {
        const list = EngineBridge.audioDevices.filter(d => d.isInput)
        return list.map(d => ({ label: d.label, value: d.value,
                                channels: d.channels !== undefined ? d.channels : 0,
                                sampleRateHz: d.sampleRateHz !== undefined ? d.sampleRateHz : 0 }))
    }
    function deviceChannels(sublabel) {
        if (!sublabel) return 0
        const hit = engineAudioDevices.find(d => d.value === sublabel)
        return hit ? hit.channels : 0
    }
    readonly property var deviceOptions: engineAudioDevices.length > 0
        ? engineAudioDevices
        : [{ label: qsTr("No input device found") }]
    readonly property var mediaSourceOptions: [
        { label: qsTr("Playlists & tracks") },
        { label: qsTr("Media File") },
        { label: qsTr("Stream Capture") }
    ]
    readonly property var audioMediaSourceOptions: [
        { label: qsTr("Select Playlist…"), value: "__browse_audio_file__" }
    ]
    readonly property var videoKinds: [
        { key: "camera", label: qsTr("Camera") },
        { key: "screen", label: qsTr("Screen") },
        { key: "media", label: qsTr("Media") },
        { key: "link", label: qsTr("Link") },
        { key: "ndi", label: qsTr("NDI") }
    ]    // Capture modes for the video dialogs' Resolution picker. The ENGINE
    readonly property var videoModes: [
        "4Kp29.97", "2560x1440p29.97", "1080p60", "1080p29.97",
        "1280x960p29.97", "960x540p29.97", "720p29.97", "640x480p29.97",
        "640x360p29.97"
    ]

    // Real video-capture roster from the engine (the platform's capture stack).
    readonly property var engineVideoDevices: EngineBridge.videoDevices
    function videoDevice(name) {
        if (!name) return null
        const hit = engineVideoDevices.find(d => d.value === name)
        return hit || null
    }
    readonly property var cameraOptions: engineVideoDevices.length > 0
        ? engineVideoDevices
        : [{ label: qsTr("No camera found") }]
    readonly property var screenOptions: {
        const list = []
        for (let i = 0; i < EngineBridge.screenDevices.length; ++i) {
            const s = EngineBridge.screenDevices[i]
            let label = s.label
            if (s.widthPx > 0 && s.heightPx > 0)
                label += qsTr(" · %1 × %2").arg(s.widthPx).arg(s.heightPx)
            if (s.primary)
                label += qsTr(" · primary")
            list.push({ label: label, value: s.label })
        }
        if (list.length === 0)
            list.push({ label: qsTr("No displays found"), disabled: true })
        return list
    }
    // NDI roster: the engine's discovery results, or one honest row saying
    // why the list is empty (SDK absent vs still browsing).
    readonly property var ndiOptions: {
        if (!EngineBridge.ndiAvailable)
            return [{ label: EngineBridge.ndiState === "notInstalled"
                             ? qsTr("NDI runtime not installed — see the notice above")
                             : qsTr("NDI unavailable — see the notice above"),
                      disabled: true }]
        if (EngineBridge.ndiSources.length === 0)
            return [{ label: qsTr("No NDI sources found on the network"),
                      disabled: true }]
        return EngineBridge.ndiSources
    }

    // Audio NDI inputs draw from the same roster — NDI sources carry audio
    // as well as video.
    function audioSourceOptions(kind) {
        if (kind === "media") return audioMediaSourceOptions
        if (kind === "ndi") return ndiOptions
        return deviceOptions
    }
    function resolveAudioSourcePick(picked, previous, target) {
        if (picked !== "__browse_audio_file__")
            return picked
        // Async — opens the shared Select Media grid; its applied/cancelled
        // handler (see settingsMediaPicker) writes the real value later.
        root.mediaPickTarget = target
        return previous
    }
    readonly property var videoMediaSourceOptions: [
        { label: qsTr("Select Playlist…"), value: "__browse_video_file__" }
    ]
    function videoSourceOptions(kind) {
        if (kind === "camera") return cameraOptions
        if (kind === "screen") return screenOptions
        if (kind === "ndi") return ndiOptions
        if (kind === "media") return videoMediaSourceOptions
        return mediaSourceOptions
    }
    // Same "Browse for file..." resolution as resolveAudioSourcePick, for
    // the video dialogs' Source field.
    function resolveVideoSourcePick(picked, previous, target) {
        if (picked !== "__browse_video_file__")
            return picked
        root.mediaPickTarget = target
        return previous
    }
    function videoKindHasAudio(kind) {
        return kind === "media" || kind === "link" || kind === "ndi"
    }
    // Modes + fps ceiling for the picked device (camera rows only — screen
    // and media have no per-device capability list yet).
    function videoModesFor(name) {
        const d = videoDevice(name)
        return (d && d.modes && d.modes.length > 0) ? d.modes : videoModes
    }
    function videoMaxFpsFor(name) {
        const d = videoDevice(name)
        return d ? d.maxFps : 0
    }

    function openAddSource(type) {
        root.addSourceType = type
        root.addSourceName = ""
        root.addSourceKind = type === "audio" ? "device" : "camera"
        root.addSourceSublabel = ""
        root.addSourceSublabelByKind = ({})   // fresh buffer per dialog session
        root.addSourceVideoMode = ""
        root.addSourceLevel = 75
        root.addSourceMuted = false
        root.addSourceDelayMs = 0
        root.addSourceChannels = 2
        root.addSourceGains = []
        root.addSourceTrims = []
        root.addSourceRoutingAuto = false
        root.addSourceRoutes = ({})
        root.addSourceMatrix = -1
        // Seed the rack from the model's template (no row exists yet to read
        // from — defaultEffectsTemplate() is the pre-row snapshot).
        root.addSourceEffects = AudioInputListModel.defaultEffectsTemplate()
        root.addSourceSelectedEffect = ""
        root.addSourceShown = true
        root.resetLink("")
        if (type === "audio") EngineBridge.refreshAudioDevices()
        else EngineBridge.refreshDevices()
        root.syncAudioMeters()
    }

    function submitAddSource() {
        if (root.addSourceKind === "link"
                && !root.linkReady(root.addSourceType === "audio" ? "addAudio" : "addVideo"))
            return
        if (root.addSourceType === "audio") {
            AudioInputListModel.addInput()
            const idx = AudioInputListModel.rowCount() - 1
            AudioInputListModel.renameInput(idx, root.addSourceName)
            AudioInputListModel.setKind(idx, root.storedKind(root.addSourceKind))
            AudioInputListModel.setSublabel(idx, root.addSourceSublabel)
            AudioInputListModel.setLevel(idx, root.addSourceLevel)
            AudioInputListModel.setMuted(idx, root.addSourceMuted)
            AudioInputListModel.setDelayMs(idx, root.addSourceDelayMs)
            AudioInputListModel.setChannels(idx, root.addSourceEffectiveChannels)
            for (let g = 0; g < root.addSourceGains.length; g++)
                AudioInputListModel.setChannelGain(idx, g, root.addSourceGains[g])
            for (let t = 0; t < root.addSourceTrims.length; t++) {
                if (!Db.isChannelOff(root.addSourceTrims[t]))
                    AudioInputListModel.setChannelTrim(idx, t, root.addSourceTrims[t])
            }
            AudioInputListModel.setRoutingAuto(idx, root.addSourceRoutingAuto)
            const routeLists = []
            for (let c = 0; c < root.addSourceEffectiveChannels; c++)
                routeLists.push(root.addSourceRoutes[c] !== undefined ? root.addSourceRoutes[c] : [])
            AudioInputListModel.setChannelRoutes(idx, routeLists)
            AudioInputListModel.setChannelMatrix(idx, root.addSourceMatrix)
            for (const e of root.addSourceEffects) {
                AudioInputListModel.setEffectEnabled(idx, e.key, e.enabled)
                AudioInputListModel.setEffectValue(idx, e.key, e.value)
                for (let slot = 0; e.gains !== undefined && slot < e.gains.length; ++slot)
                    AudioInputListModel.setEqBand(idx, slot, e.gains[slot])
            }
        } else {
            VideoSourceListModel.addSourceWith(root.addSourceName, root.storedKind(root.addSourceKind),
                                               root.addSourceSublabel,
                                               root.addSourceLevel,
                                               root.addSourceMuted)
            VideoSourceListModel.setMode(VideoSourceListModel.rowCount() - 1,
                                         root.addSourceVideoMode)
            VideoSourceListModel.setChannelMatrix(VideoSourceListModel.rowCount() - 1,
                                                  root.addSourceMatrix)
        }
        root.addSourceShown = false
        root.syncAudioMeters()   // release the Add dialog's hold
    }

    // ---- Edit Video Source dialog ----
    property int editVideoIndex: -1
    property string editVideoName: ""
    property string editVideoKind: "camera"
    property string editVideoSublabel: ""
    // Per-kind memory for the Source field — see editAudioSublabelByKind.
    property var editVideoSublabelByKind: ({})
    property string editVideoMode: ""
    property bool editVideoMuted: false
    property real editVideoLevel: 75

    function openEditVideo(index) {
        const data = VideoSourceListModel.getSource(index)
        root.editVideoIndex = index
        root.editVideoName = (data.kind === "media" && String(data.sublabel || "") !== ""
                              && root.nameIsAutomatic(data.name, ""))
            ? root.fileTitleOf(data.sublabel) : data.name   // an un-renamed media source shows its file's name
        root.editVideoSublabelByKind = ({})   // fresh buffer per row
        root.editVideoKind = root.shownKind(data.kind, data.sublabel)
        root.editVideoSublabel = data.sublabel
        root.resetLink(root.editVideoKind === "link" ? data.sublabel : "")
        root.editVideoMode = data.mode !== undefined ? data.mode : ""
        root.editVideoMuted = data.muted
        root.editVideoLevel = data.level
        // Ask for a current roster; the platform's device probing runs off-thread.
        EngineBridge.refreshDevices()
    }
    function saveEditVideo() {
        if (root.editVideoIndex < 0)
            return
        if (root.editVideoKind === "link" && !root.linkReady("editVideo"))
            return
        VideoSourceListModel.renameSource(root.editVideoIndex, root.editVideoName)
        VideoSourceListModel.setKind(root.editVideoIndex, root.storedKind(root.editVideoKind))
        VideoSourceListModel.setSublabel(root.editVideoIndex, root.editVideoSublabel)
        VideoSourceListModel.setMode(root.editVideoIndex, root.editVideoMode)
        VideoSourceListModel.setMuted(root.editVideoIndex, root.editVideoMuted)
        VideoSourceListModel.setLevel(root.editVideoIndex, root.editVideoLevel)
        // This source's file is playing right now: the new level/mute applies to what is heard.
        if (root.storedKind(root.editVideoKind) === "media" && LiveOutputService.mediaOnAir
                && String(LiveOutputService.mediaPath).replace(/\\/g, "/").toLowerCase()
                   === String(root.editVideoSublabel).replace(/\\/g, "/").toLowerCase())
            LiveOutputService.setMediaLevel(root.editVideoLevel, root.editVideoMuted)
        root.editVideoIndex = -1
    }

    // ---- Bus dialog (Add + Edit share one form) ----
    property bool busDialogOpen: false
    property bool busDialogIsAdd: false
    property int editBusIndex: -1
    property string editBusName: ""
    property string editBusType: "audio"
    property string editBusOriginalType: "audio"
    property real editBusLevel: 75
    property bool editBusMuted: false

    function openEditBus(index) {
        const data = BusListModel.getBus(index)
        root.editBusIndex = index
        root.editBusName = data.name
        root.editBusType = data.type
        root.editBusOriginalType = data.type
        root.editBusLevel = data.level
        root.editBusMuted = data.muted
        root.editBusTemplateId = data.type === "template" ? String(data.templateId || "") : root.defaultBusTemplateId()
        root.editBusTemplateLocked = false
        busMix.selected = ""
        MixService.open(String(data.engineId))
        root.busDialogOpen = true
        root.busDialogIsAdd = false
    }
    // The design a template bus is made from (the Buses category). "" = none.
    property string editBusTemplateId: ""
    function defaultBusTemplateId() {
        const list = root.busTemplates
        for (let i = 0; i < list.length; ++i) {
            if (list[i].isDefault === true)
                return String(list[i].id)
        }
        return list.length > 0 ? String(list[0].id) : ""
    }
    function busTemplateIndex(id) {
        const want = String(id || "")
        for (let i = 0; i < root.busTemplates.length; ++i) {
            if (String(root.busTemplates[i].id) === want)
                return i
        }
        return -1
    }
    function busTemplateName(id) {
        const at = root.busTemplateIndex(id)
        return at >= 0 ? String(root.busTemplates[at].name || "") : ""
    }
    // SelectField carries the LABEL (the name); the bus stores the design ID.
    function busTemplateIdForName(name) {
        const want = String(name || "")
        for (let i = 0; i < root.busTemplates.length; ++i) {
            if (String(root.busTemplates[i].name || "") === want)
                return String(root.busTemplates[i].id)
        }
        return ""
    }

    function openAddBus() {
        root.editBusIndex = -1
        root.editBusName = ""
        root.editBusType = "audio"
        root.editBusOriginalType = "audio"
        root.editBusTemplateId = root.defaultBusTemplateId()
        root.editBusLevel = 75
        root.editBusMuted = false
        root.busDialogOpen = true
        root.busDialogIsAdd = true
    }
    // Picking a template makes its bus: the design IS the bus's windows, so there
    // is nothing else to place. Closes the dialog on success.
    function createTemplateBus(templateId) {
        const id = String(templateId === undefined || templateId === null ? "" : templateId).trim()
        if (id === "") {
            root.editBusTemplateLocked = true
            return
        }
        const design = TemplateLibraryService.designs().filter((d) => String(d.id) === id)[0]
        const name = root.editBusName.trim() !== "" ? root.editBusName
                   : String(design ? design.name : "")
        const made = BusListModel.addTemplateBus(name, id)
        if (made < 0) {
            EventBus.notify(qsTr("The template bus could not be created. Try again."),
                            "warning", qsTr("Bus"), "av.templateBus.failed")
            return
        }
        BusListModel.setLevel(made, root.editBusLevel)
        BusListModel.setMuted(made, root.editBusMuted)
        root.editBusTemplateLocked = false
        root.busDialogOpen = false
    }
    // Set when Add Bus was pressed with no template chosen: the dropdown says why
    // instead of the dialog closing on nothing.
    property bool editBusTemplateLocked: false
    function saveBusDialog() {
        if (root.busDialogIsAdd && root.editBusType === "template") {
            root.createTemplateBus(root.editBusTemplateId)
            return
        }
        if (!root.busDialogIsAdd && root.editBusType === "template"
                && String(root.editBusTemplateId || "").trim() === "") {
            root.editBusTemplateLocked = true
            return
        }
        if (root.busDialogIsAdd) {
            BusListModel.addBus(root.editBusName, root.editBusType)
            const idx = BusListModel.rowCount() - 1
            BusListModel.setLevel(idx, root.editBusLevel)
            BusListModel.setMuted(idx, root.editBusMuted)
        } else {
            if (root.editBusIndex < 0)
                return
            BusListModel.renameBus(root.editBusIndex, root.editBusName)
            BusListModel.setType(root.editBusIndex, root.editBusType)
            if (root.editBusType === "template")
                BusListModel.setTemplateId(root.editBusIndex, root.editBusTemplateId)
            BusListModel.setLevel(root.editBusIndex, root.editBusLevel)
            BusListModel.setMuted(root.editBusIndex, root.editBusMuted)
        }
        root.busDialogOpen = false
    }
    // ---- Bus templates: LISTED here, never created here -----------------------
    property int templateRev: 0
    readonly property var busTemplates: {
        Deps.on(root.templateRev)
        // The same rule as every other picker (what the template holds, then where it is filed).
        const fits = TemplateLibraryService.choices("buses").map((c) => String(c.key))
        return TemplateLibraryService.designs().filter((d) => fits.indexOf(String(d.id)) >= 0)
    }
    // How many WINDOWS a template carries: its bus items, which is what an output
    // will fill with the feeds each one names.
    function busTemplateWindows(design) {
        const blocks = design && design.blocks ? design.blocks : []
        let n = 0
        for (let i = 0; i < blocks.length; ++i) {
            if (String(blocks[i].kind || "") === "bus")
                ++n
        }
        return n
    }
    Connections {
        target: TemplateLibraryService
        function onChanged() { root.templateRev++ }
    }

    function busRoutedAudio() {
        root.modelsRev
        return root.editBusIndex < 0 ? [] : BusListModel.getBus(root.editBusIndex).routedAudioInputs
    }
    function busRoutedVideo() {
        root.modelsRev
        return root.editBusIndex < 0 ? [] : BusListModel.getBus(root.editBusIndex).routedVideoSources
    }

    // ---- Row removal (right-click menu + Edit dialogs' Delete) ----
    function removeAudioFixingRoutes(index) {
        for (let b = BusListModel.rowCount() - 1; b >= 0; --b)
            if (BusListModel.getBus(b).routedAudioInputs.indexOf(index) >= 0)
                BusListModel.disconnectAudioRoute(b, index)
        AudioInputListModel.removeInput(index)
        BusListModel.pruneOrphanSourceEdges()
    }
    function removeVideoFixingRoutes(index) {
        for (let b = BusListModel.rowCount() - 1; b >= 0; --b)
            if (BusListModel.getBus(b).routedVideoSources.indexOf(index) >= 0)
                BusListModel.disconnectVideoRoute(b, index)
        VideoSourceListModel.removeSource(index)
        BusListModel.pruneOrphanSourceEdges()   // same belt, video side
    }

    // Delete confirm state — one dialog serves all three columns.
    property string deleteTargetType: ""   // "audio" | "video" | "bus"
    property int deleteTargetIndex: -1
    property string deleteTargetName: ""
    function requestDelete(type, index, name) {
        root.deleteTargetType = type
        root.deleteTargetIndex = index
        root.deleteTargetName = name
    }
    function confirmDelete() {
        if (root.deleteTargetIndex < 0)
            return
        if (root.deleteTargetType === "audio")
            root.removeAudioFixingRoutes(root.deleteTargetIndex)
        else if (root.deleteTargetType === "video")
            root.removeVideoFixingRoutes(root.deleteTargetIndex)
        else if (root.deleteTargetType === "bus")
            BusListModel.deleteBus(root.deleteTargetIndex)   // the operator's delete: its notice offers the Undo
        root.deleteTargetIndex = -1
    }

    // ---- Which video rows are really delivering frames ----------------------
    property var liveVideoRows: ({})
    property int liveVideoRev: 0
    function setVideoLive(index, on) {
        if ((root.liveVideoRows[index] === true) === !!on)
            return
        const next = {}
        for (const k in root.liveVideoRows)
            next[k] = root.liveVideoRows[k]
        if (on)
            next[index] = true
        else
            delete next[index]
        root.liveVideoRows = next
        root.liveVideoRev++
    }
    function videoLive(index) {
        void root.liveVideoRev
        return root.liveVideoRows[index] === true
    }

    // ---- Drag-to-connect ----
    property bool dragConnectActive: false
    property string dragConnectFrom: ""   // "audio" | "video"
    property int dragConnectIndex: -1
    property point dragConnectStart
    property point dragConnectPos

    function dragPoint(sceneX, sceneY) {
        return board.mapFromItem(null, sceneX, sceneY)
    }
    function startDragConnect(kindName, srcIndex, sceneX, sceneY) {
        root.dragConnectFrom = kindName
        root.dragConnectIndex = srcIndex
        root.dragConnectStart = root.dragPoint(sceneX, sceneY)
        root.dragConnectPos = root.dragConnectStart
        root.dragConnectActive = true
    }
    function updateDragConnect(sceneX, sceneY) {
        root.dragConnectPos = root.dragPoint(sceneX, sceneY)
    }
    property int dragConnectFromBus: -1
    function startDragConnectFromBus(kindName, busIndex, sceneX, sceneY) {
        root.dragConnectFrom = kindName
        root.dragConnectFromBus = busIndex
        root.dragConnectStart = root.dragPoint(sceneX, sceneY)
        root.dragConnectPos = root.dragConnectStart
        root.dragConnectActive = true
    }
    function finishDragConnectFromBus(kindName, busIndex, sceneX, sceneY) {
        root.dragConnectActive = false
        root.dragConnectFromBus = -1
        const p = root.dragPoint(sceneX, sceneY)
        const s = root.sourceIndexAt(kindName, p)
        if (s < 0) {
            // Not on a source card: a VIDEO drag that ends on a TEMPLATE bus gives that
            // bus this bus's feeds (see routeBusIntoTemplate).
            if (kindName === "video") {
                const target = root.busIndexAt(p)
                if (target >= 0 && target !== busIndex) {
                    const rootRef = root
                    Qt.callLater(() => rootRef.routeBusIntoTemplate(busIndex, target))
                }
            }
            return
        }
        const refusal = BusListModel.connectRefusal(kindName, s, busIndex)
        if (refusal !== "") {
            root.refuseDrop(kindName, s, busIndex, true, refusal)
            return
        }
        const rootRef = root
        Qt.callLater(() => {
            rootRef.flashSource(kindName, s, rootRef.addRoute(kindName, busIndex, s))
        })
    }
    function routeBusIntoTemplate(fromBus, templateBus) {
        const from = BusListModel.getBus(fromBus)
        const to = BusListModel.getBus(templateBus)
        if (!from || !to || String(to.type) !== "template")
            return
        const fromName = String(from.name || "")
        const toName = String(to.name || "")
        const sources = from.routedVideoSources !== undefined ? from.routedVideoSources : []
        if (sources.length === 0) {
            EventBus.notify(qsTr("“%1” has no video source routed in, so there is no feed to give “%2”.")
                            .arg(fromName).arg(toName),
                            "info", qsTr("Audio & Video"), "av.busToTemplate.empty")
            return
        }
        let added = 0
        for (let i = 0; i < sources.length; ++i) {
            const why = BusListModel.connectRefusal("video", sources[i], templateBus)
            if (why === "already-connected") {
                ++added                    // already feeding it: that is the goal met
                continue
            }
            if (why !== "")
                continue
            if (BusListModel.connectVideoRoute(templateBus, sources[i]))
                ++added
        }
        if (added === 0) {
            EventBus.notify(qsTr("“%1” could not be routed into “%2”.")
                            .arg(fromName).arg(toName),
                            "warning", qsTr("Audio & Video"), "av.busToTemplate.refused")
            return
        }
        EventBus.notify(qsTr("“%1” now feeds “%2”.").arg(fromName).arg(toName),
                        "info", qsTr("Audio & Video"), "av.busToTemplate.ok")
    }
    function addRoute(kindName, busIndex, srcIndex) {
        return kindName === "audio"
                ? BusListModel.connectAudioRoute(busIndex, srcIndex)
                : BusListModel.connectVideoRoute(busIndex, srcIndex)
    }
    function cardIndexAt(repeater, rowCount, p) {
        if (!repeater)
            return -1
        for (let i = 0; i < repeater.count; ++i) {
            const card = repeater.itemAt(i)
            if (!card || !card.visible)
                continue
            if (i >= rowCount || card.index !== i)
                continue
            const local = card.mapFromItem(board, p.x, p.y)
            if (local.x >= -20 && local.x <= card.width + 20
                && local.y >= -6 && local.y <= card.height + 6)
                return i
        }
        return -1
    }
    function sourceIndexAt(kindName, p) {
        const isAudio = kindName === "audio"
        const count = isAudio ? AudioInputListModel.rowCount() : VideoSourceListModel.rowCount()
        const hit = root.cardIndexAt(isAudio ? audioCards : videoCards, count, p)
        if (hit >= 0)
            return hit
        const colX = isAudio ? board.audioX : board.videoX
        const colW = isAudio ? board.colW : board.vidColW
        const rowH = isAudio ? board.rowH : board.vidRowH
        if (count === 0)
            return -1
        if (p.x < colX - 20 || p.x > colX + colW + 20)
            return -1
        const relY = p.y - board.headerH
        if (relY < 0)
            return -1
        const step = rowH + board.rowGap
        return Math.max(0, Math.min(count - 1, Math.floor(relY / step)))
    }
    function lineClickedAt(x, y) {
        const pairs = board.connectorPairs()
        const SAMPLES = 17
        const CATCH = 12
        let best = -1
        let bestDist = Infinity
        for (let i = 0; i < pairs.length; ++i) {
            const p = pairs[i]
            // Same control points the drawn ShapePath uses: both control
            // x's at the horizontal midpoint, at the two endpoint y's.
            const cx = (p.x1 + p.x2) / 2
            const c1x = cx, c1y = p.y1, c2x = cx, c2y = p.y2
            for (let s = 0; s < SAMPLES; ++s) {
                const t = s / (SAMPLES - 1)
                const u = 1 - t
                // Cubic Bézier: (1-t)³P0 + 3(1-t)²tC1 + 3(1-t)t²C2 + t³P3.
                const b0 = u * u * u, b1 = 3 * u * u * t, b2 = 3 * u * t * t, b3 = t * t * t
                const px = b0 * p.x1 + b1 * c1x + b2 * c2x + b3 * p.x2
                const py = b0 * p.y1 + b1 * c1y + b2 * c2y + b3 * p.y2
                const dx = x - px, dy = y - py
                const d = dx * dx + dy * dy
                if (d < bestDist) {
                    bestDist = d
                    best = i
                }
            }
        }
        if (best >= 0 && bestDist <= CATCH * CATCH) {
            const p = pairs[best]
            root.disconnectRoute(p.kind, p.busIndex, p.srcIndex)
        }
    }

    function disconnectRoute(kindName, busIndex, srcIndex) {
        if (kindName === "audio")
            BusListModel.toggleAudioRoute(busIndex, srcIndex)
        else
            BusListModel.toggleVideoRoute(busIndex, srcIndex)
    }

    function finishDragConnect(kindName, srcIndex, sceneX, sceneY) {
        root.dragConnectActive = false
        const p = root.dragPoint(sceneX, sceneY)
        const b = root.busIndexAt(p)
        if (b < 0)
            return
        const refusal = BusListModel.connectRefusal(kindName, srcIndex, b)
        if (refusal !== "") {
            root.refuseDrop(kindName, srcIndex, b, false, refusal)   // red card + the reason
            return
        }
        const rootRef = root
        Qt.callLater(() => {
            rootRef.flashBus(b, rootRef.addRoute(kindName, b, srcIndex))
        })
    }
    property int flashBusIndex: -1
    property bool flashBusOk: false
    function flashBus(busIndex, ok) {
        root.flashBusIndex = busIndex
        root.flashBusOk = ok
        dropFlashTimer.restart()
    }
    Timer {
        id: dropFlashTimer
        interval: 600
        onTriggered: {
            root.flashBusIndex = -1
            root.flashSourceIndex = -1
        }
    }

    property string flashSourceKind: ""
    property int flashSourceIndex: -1
    property bool flashSourceOk: false
    function flashSource(kindName, rowIndex, ok) {
        root.flashSourceKind = kindName
        root.flashSourceIndex = rowIndex
        root.flashSourceOk = ok
        dropFlashTimer.restart()   // one timer for both ends: one gesture, one pulse
    }
    // Is this source row the live TARGET of a bus-originated drag?
    function sourceDragHover(kindName, rowIndex) {
        return root.dragConnectActive && root.dragConnectFromBus >= 0
                && root.dragConnectFrom === kindName
                && root.dragConnectHoverSource === rowIndex
    }
    // Is this source row showing a finished drop's own answer?
    function sourceFlashOn(kindName, rowIndex) {
        return root.flashSourceKind === kindName && root.flashSourceIndex === rowIndex
    }

    function dropRefusalTextFor(code, kindName, srcIndex, busIndex) {
        const busName = (BusListModel.getBus(busIndex) || {}).name ?? ""
        const src = kindName === "audio" ? (AudioInputListModel.getInput(srcIndex) || {})
                                         : (VideoSourceListModel.getSource(srcIndex) || {})
        const srcName = src.name ?? ""
        switch (code) {
        case "bus-has-video":
            return qsTr("\u201C%1\u201D already carries a video source. Remove that route first \u2014 a bus shows one video source at a time.").arg(busName)
        case "template-bus-has-audio":
            return qsTr("\u201C%1\u201D is a template bus \u2014 it takes one audio input. Remove the input it already carries first.").arg(busName)
        case "template-has-no-windows":
            return qsTr("\u201C%1\u201D is built from a template that has no bus items, so there is no window to show this feed. Add bus items to the template in Edit \u00b7 Templates under Buses first.").arg(busName)
        case "already-connected":
            return qsTr("\u201C%1\u201D is already routed into \u201C%2\u201D.").arg(srcName).arg(busName)
        case "audio-only-bus":
            return qsTr("\u201C%1\u201D is an audio-only bus \u2014 it has no video to route into.").arg(busName)
        case "engine-refused":
            return qsTr("The engine refused that route into \u201C%1\u201D (signal type or a loop).").arg(busName)
        case "no-source-row":
            return qsTr("The board moved under the drag \u2014 that row is not where the drop landed. Drag again.")
        default:
            return qsTr("That route was refused (%1).").arg(code === "" ? qsTr("no reason reported") : code)
        }
    }
    function refuseDrop(kindName, srcIndex, busIndex, refusedSourceEnd, code) {
        if (refusedSourceEnd)
            root.flashSource(kindName, srcIndex, false)
        else
            root.flashBus(busIndex, false)
        const refusal = (code === undefined || code === "")
                        ? BusListModel.connectRefusal(kindName, srcIndex, busIndex) : code
        EventBus.notify(root.dropRefusalTextFor(refusal, kindName, srcIndex, busIndex),
                        "warning", qsTr("Audio & Video"), "ui.avboard.routeRefused")
    }
    function busIndexAt(p) {
        const count = BusListModel.rowCount()
        const hit = root.cardIndexAt(busCards, count, p)
        if (hit >= 0)
            return hit
        if (count === 0)
            return -1
        if (p.x < board.busX - 20 || p.x > board.busX + board.busColW + 20)
            return -1
        const relY = p.y - board.headerH
        if (relY < 0)
            return -1
        const step = board.rowH + board.rowGap
        return Math.max(0, Math.min(count - 1, Math.floor(relY / step)))
    }
    readonly property int dragConnectHoverBus:
        root.dragConnectActive && root.dragConnectFromBus < 0
            ? root.busIndexAt(root.dragConnectPos) : -1
    // The inverse, for a bus-originated drag.
    readonly property int dragConnectHoverSource:
        root.dragConnectActive && root.dragConnectFromBus >= 0
            ? root.sourceIndexAt(root.dragConnectFrom, root.dragConnectPos) : -1
    function dropAllowed(kindName, srcIndex, busIndex) {
        return BusListModel.canConnect(kindName, srcIndex, busIndex)
    }
    readonly property bool dragConnectCompat: {
        if (root.dragConnectFromBus >= 0) {
            if (root.dragConnectHoverSource < 0)
                return false
            return root.dropAllowed(root.dragConnectFrom, root.dragConnectHoverSource,
                                    root.dragConnectFromBus)
        }
        if (root.dragConnectHoverBus < 0)
            return false
        return root.dropAllowed(root.dragConnectFrom, root.dragConnectIndex,
                                root.dragConnectHoverBus)
    }

    Text {
        id: pageHeader
        x: Theme.space6
        y: Theme.space6
        text: qsTr("Audio & Video")
        color: Theme.textPrimary
        font.family: Theme.fontFamily
        font.pixelSize: Theme.textXl
        font.weight: Font.DemiBold
    }

    // The board sits on the same checkerboard canvas Settings · Routing uses, so the two wiring
    // pages read as one family; the page scrolls inside it when the rosters grow long.
    Rectangle {
        id: canvas
        anchors.left: parent.left
        anchors.leftMargin: Theme.space6
        anchors.right: parent.right
        anchors.rightMargin: Theme.space6 + Theme.space2
        anchors.top: pageHeader.bottom
        anchors.topMargin: Theme.space3
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.space6
        radius: Theme.radiusLg
        color: Theme.windowBg
        border.color: Theme.border
        border.width: 1
        clip: true

        Checkerboard {
            anchors.fill: parent
            tileSize: 13
        }
    }

    Flickable {
        id: flick
        anchors.fill: canvas
        anchors.margins: 1
        contentWidth: width
        contentHeight: layout.height + Theme.space4 * 2
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: !root.dragConnectActive

        Column {
            id: layout
            x: Theme.space5
            y: Theme.space4
            width: flick.width - Theme.space5 * 2
            spacing: Theme.space6

            // ---- Routing board ----
            Item {
                id: board
                objectName: "selfTestAvBoard"

                width: layout.width
                // Same gutter and card width cap as Settings · Routing, so the two wiring pages carry cards of one size.
                readonly property real gutterW: 44
                readonly property real columnsRoom: Math.max(240, board.width - board.gutterW * 2)
                readonly property real wantColW: 240
                readonly property real wantBusColW: 240
                // The video column is the SAME width as the header chip above it (it used to run 36px wider, past the chip); its thumbnail shrinks instead.
                readonly property real wantVidColW: 240
                readonly property real colScale: Math.min(1, columnsRoom / (wantColW + wantBusColW + wantVidColW))
                readonly property real colW: wantColW * colScale
                readonly property real busColW: wantBusColW * colScale
                readonly property real vidColW: wantVidColW * colScale
                readonly property int rowH: 64
                readonly property int vidRowH: board.rowH
                readonly property int rowGap: Theme.space3
                readonly property int headerBoxH: 40
                readonly property int headerH: headerBoxH + rowGap
                // The three columns are centred as a group (as Routing centres its own), so a wide
                // window grows the margins, not the cards.
                readonly property real groupLeft: Math.max(0, (board.width - (board.colW + board.busColW + board.vidColW + board.gutterW * 2)) / 2)
                readonly property real audioX: board.groupLeft
                readonly property real busX: board.audioX + board.colW + board.gutterW
                readonly property real videoX: board.busX + board.busColW + board.gutterW

                function audioPortY(i) {
                    return board.headerH + i * (board.rowH + board.rowGap) + board.rowH / 2
                }
                function busPortY(i) {
                    return board.headerH + i * (board.rowH + board.rowGap) + board.rowH / 2
                }
                function videoPortY(i) {
                    return board.headerH + i * (board.vidRowH + board.rowGap) + board.vidRowH / 2
                }
                function connectorPairs() {
                    root.modelsRev
                    const pairs = []
                    const busCount = BusListModel.rowCount()
                    const audioRows = AudioInputListModel.rowCount()
                    const videoRows = VideoSourceListModel.rowCount()
                    for (let b = 0; b < busCount; ++b) {
                        const bus = BusListModel.getBus(b)
                        const by = board.busPortY(b)
                        for (const ai of bus.routedAudioInputs) {
                            if (ai < 0 || ai >= audioRows)
                                continue
                            pairs.push({ x1: board.audioX + board.colW, y1: board.audioPortY(ai),
                                         x2: board.busX, y2: by, color: Theme.success,
                                         kind: "audio", busIndex: b, srcIndex: ai })
                        }
                        for (const vi of bus.routedVideoSources) {
                            if (vi < 0 || vi >= videoRows)
                                continue
                            pairs.push({ x1: board.videoX, y1: board.videoPortY(vi),
                                         x2: board.busX + board.busColW, y2: by,
                                         color: bus.type === "audio" ? Theme.danger : Theme.info,
                                         kind: "video", busIndex: b, srcIndex: vi })
                        }
                    }
                    return pairs
                }

                height: {
                    Deps.on(root.modelsRev)   // (a bare read is dropped when this compiles — Deps.qml)
                    // Each column spans with its own row height; the board
                    // must fit the tallest.
                    return Math.max(board.headerH + AudioInputListModel.rowCount() * (board.rowH + board.rowGap),
                                    board.headerH + BusListModel.rowCount() * (board.rowH + board.rowGap),
                                    board.headerH + VideoSourceListModel.rowCount() * (board.vidRowH + board.rowGap),
                                    board.headerH + board.rowH)
                }

                Repeater {
                    model: board.connectorPairs()
                    delegate: Shape {
                        id: connector
                        required property var modelData
                        anchors.fill: parent
                        z: -1
                        preferredRendererType: Shape.CurveRenderer

                        readonly property bool isAudio: connector.modelData.kind === "audio"
                        readonly property real srcLevel: {
                            if (!connector.isAudio)
                                return 0
                            void root.audioMeterList
                            void root.modelsRev
                            const data = AudioInputListModel.getInput(connector.modelData.srcIndex)
                            if (!data)
                                return 0
                            return root.inputMixLevel(connector.modelData.srcIndex, data.sublabel)
                        }
                        readonly property bool busMuted: {
                            void root.modelsRev
                            const b = BusListModel.getBus(connector.modelData.busIndex)
                            return !!b && b.muted === true
                        }
                        // An audio wire flows whenever its input is delivering ANY signal (a hair above silence), not only
                        // once it is loud: the dots used to appear only past a 1% level, so a quiet voice or a distant mic
                        // showed a dead wire. How strongly they read follows the level (see dotColor / dotWidth).
                        readonly property bool flows: !connector.busMuted
                            && (connector.isAudio ? connector.srcLevel > 0.0008
                                                  : root.videoLive(connector.modelData.srcIndex))
                        // 0 (barely there) .. 1 (loud). The meter is perceptual, so a gentle gain already reads well.
                        readonly property real strength: connector.isAudio ? Math.min(1, connector.srcLevel * 5) : 1
                        // Low level = a faint but VISIBLE dot (never below ~38% alpha), full brightness when loud.
                        readonly property color dotColor: {
                            const base = Qt.lighter(connector.modelData.color, 1.55)
                            return Qt.rgba(base.r, base.g, base.b, 0.38 + 0.62 * connector.strength)
                        }
                        readonly property real dotWidth: connector.isAudio ? 2.6 + 1.4 * connector.strength : 2.2
                        readonly property real period: connector.isAudio ? 3.6 : 10
                        readonly property int cycleMs: connector.isAudio ? 800 : 700

                        ShapePath {
                            strokeColor: connector.modelData.color
                            strokeWidth: 2
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            startX: connector.modelData.x1
                            startY: connector.modelData.y1
                            PathCubic {
                                x: connector.modelData.x2
                                y: connector.modelData.y2
                                control1X: connector.modelData.x1 + (connector.modelData.x2 - connector.modelData.x1) * 0.5
                                control1Y: connector.modelData.y1
                                control2X: connector.modelData.x1 + (connector.modelData.x2 - connector.modelData.x1) * 0.5
                                control2Y: connector.modelData.y2
                            }
                        }

                        ShapePath {
                            strokeColor: connector.flows ? connector.dotColor : "transparent"
                            strokeWidth: connector.dotWidth
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            strokeStyle: ShapePath.DashLine
                            dashPattern: connector.isAudio ? [0.05, 3.55] : [6, 4]
                            dashOffset: 0
                            NumberAnimation on dashOffset {
                                from: connector.period
                                to: 0
                                duration: connector.cycleMs
                                loops: Animation.Infinite
                                running: connector.flows
                            }
                            startX: connector.modelData.x1
                            startY: connector.modelData.y1
                            PathCubic {
                                x: connector.modelData.x2
                                y: connector.modelData.y2
                                control1X: connector.modelData.x1 + (connector.modelData.x2 - connector.modelData.x1) * 0.5
                                control1Y: connector.modelData.y1
                                control2X: connector.modelData.x1 + (connector.modelData.x2 - connector.modelData.x1) * 0.5
                                control2Y: connector.modelData.y2
                            }
                        }
                    }
                }

                // ---- Line hit-testing — ONE layer for ALL lines, sitting
                MouseArea {
                    id: lineHitLayer
                    anchors.fill: parent
                    acceptedButtons: Qt.RightButton
                    cursorShape: Qt.ArrowCursor

                    onClicked: (mouse) => root.lineClickedAt(mouse.x, mouse.y)
                }

                // ---- Audio Inputs column ----
                Column {
                    x: board.audioX
                    y: 0
                    width: board.colW
                    spacing: board.rowGap

                    Item {
                        width: board.colW
                        height: board.headerBoxH

                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.radiusMd
                            color: Theme.inset
                            border.width: 1
                            border.color: Theme.border
                        }

                        Column {
                            anchors.left: parent.left
                            anchors.leftMargin: 14
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Text {
                                text: qsTr("AUDIO INPUTS")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: 12
                                font.weight: Font.Bold
                            }
                        }

                        AppButton {
                            objectName: "selfTestAvAddAudio"
                            anchors.right: parent.right
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            text: "+"
                            fontSize: 20
                            variant: "ghost"
                            horizontalPadding: Theme.space3
                            onClicked: root.openAddSource("audio")
                        }
                    }

                    Repeater {
                        id: audioCards
                        model: AudioInputListModel

                        delegate: Rectangle {
                            id: inRow
                            SelectableRow { selection: avPicks; key: "audio:" + inRow.index; orderedKeys: () => root.avKeys("audio") }
                            required property int index
                            required property string name
                            required property string sublabel
                            required property real level
                            required property bool muted

                            InViewProbe {
                                id: inRowProbe
                                target: inRow
                                onInViewChanged: root.setRowInView("audio", inRow.index, inRowProbe.inView)
                            }

                            width: board.colW
                            height: board.rowH
                            radius: Theme.radiusMd
                            color: root.sourceDragHover("audio", inRow.index)
                                   ? (root.dragConnectCompat
                                      ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                      : Qt.rgba(Theme.danger.r, Theme.danger.g, Theme.danger.b, 0.15))
                                   : Theme.inset
                            border.width: (root.sourceDragHover("audio", inRow.index)
                                           || root.sourceFlashOn("audio", inRow.index)) ? 1.5 : 0
                            border.color: root.sourceFlashOn("audio", inRow.index)
                                          ? (root.flashSourceOk ? Theme.success : Theme.danger)
                                          : root.dragConnectCompat ? Theme.accent : Theme.danger

                            // Right-click: Edit / Duplicate / Delete — the
                            // same menu every row in this board gets.
                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.RightButton
                                cursorShape: Qt.ArrowCursor
                                onClicked: (mouse) => {
                                    rowMenu.openAt(inRow, mouse.x, mouse.y, root.Window.contentItem)
                                    rowMenu.rowKind = "audio"
                                    rowMenu.rowIndex = inRow.index
                                    rowMenu.rowName = inRow.name
                                }
                            }

                            StatusDot {
                                x: 12; y: 14
                                width: 8; height: 8
                                status: {
                                    Deps.on(root.modelsRev)
                                    Deps.on(SourceHealth.rev)
                                    return SourceHealth.source(inRow.sublabel, "audio")
                                }
                            }

                            Text {
                                x: 28; y: 8
                                width: board.colW - 100
                                text: inRow.name
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textSm
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }

                            // No LIVE pill: the dot, the meter and the wire already say it is live. Only the
                            // exception is written — a muted input says so (mute itself is in Edit).
                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 12
                                anchors.top: parent.top
                                anchors.topMargin: 10
                                visible: inRow.muted
                                text: qsTr("MUTED")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                                font.weight: Font.DemiBold
                                font.letterSpacing: 0.6
                            }

                            Text {
                                x: 28; y: 28
                                width: 150
                                visible: inRow.sublabel !== ""
                                text: inRow.sublabel
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                                elide: Text.ElideRight
                            }

                            SourceMeter {
                                objectName: "selfTestAudioRowMeter_" + inRow.index
                                x: 28; y: 47
                                width: board.colW - 90
                                channels: root.inputChannels(inRow.index)
                                levels: inRow.sublabel === "" ? [0, 0]
                                                              : root.inputChannelLevels(inRow.index, inRow.sublabel)
                                // Color follows the VALUE (VU zones) — the
                                // old hardcoded green read "safe" at 100.
                            }

                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 8
                                text: qsTr("Edit")
                                color: Theme.accentLight
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                                font.weight: Font.Medium

                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -6
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.openEditAudio(inRow.index)
                                }
                            }

                            PortDot {
                                id: inPortDot
                                objectName: "selfTestAudioPort_" + inRow.index
                                anchors.right: parent.right
                                anchors.rightMargin: -4
                                anchors.verticalCenter: parent.verticalCenter
                                accent: Theme.success
                                dragActive: root.dragConnectActive && root.dragConnectFrom === "audio"
                                            && root.dragConnectIndex === inRow.index
                                onConnectStarted: (x, y) => root.startDragConnect("audio", inRow.index, x, y)
                                onConnectMoved: (x, y) => root.updateDragConnect(x, y)
                                onConnectFinished: (x, y) => root.finishDragConnect("audio", inRow.index, x, y)
                            }
                        }
                    }
                }

                // ---- Buses & Routing column ----
                Column {
                    x: board.busX
                    y: 0
                    width: board.busColW
                    spacing: board.rowGap

                    Item {
                        width: board.busColW
                        height: board.headerBoxH

                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.radiusMd
                            color: Theme.inset
                            border.width: 1
                            border.color: Theme.border
                        }

                        Column {
                            anchors.left: parent.left
                            anchors.leftMargin: 14
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Text {
                                text: qsTr("BUSES & ROUTING")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: 12
                                font.weight: Font.Bold
                            }
                        }

                        AppButton {
                            objectName: "selfTestAvAddBus"
                            anchors.right: parent.right
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            text: "+"
                            fontSize: 20
                            variant: "ghost"
                            horizontalPadding: Theme.space3
                            onClicked: root.openAddBus()
                        }
                    }

                    Repeater {
                        id: busCards
                        model: BusListModel

                        delegate: Rectangle {
                            id: busRow
                            objectName: "selfTestBusCard_" + busRow.index
                            SelectableRow { selection: avPicks; key: "bus:" + busRow.index; orderedKeys: () => root.avKeys("bus") }
                            required property int index
                            required property string name
                            required property string type
                            required property real level
                            required property bool muted
                            required property var routedAudioInputs
                            required property var routedVideoSources

                            readonly property color typeColor: busRow.type === "audio" ? Theme.success
                                                              : busRow.type === "video" ? Theme.info
                                                              : busRow.type === "template" ? Theme.wireStyle
                                                              : Theme.accent
                            readonly property string typeLabel: busRow.type === "audio" ? qsTr("AUDIO")
                                                               : busRow.type === "video" ? qsTr("VIDEO")
                                                               : busRow.type === "template" ? qsTr("TEMPLATE")
                                                               : qsTr("BOTH")
                            readonly property int srcCount: busRow.routedAudioInputs.length + busRow.routedVideoSources.length

                            width: board.busColW
                            height: board.rowH
                            radius: Theme.radiusMd
                            color: {
                                if (root.dragConnectActive && root.dragConnectHoverBus === busRow.index)
                                    return root.dragConnectCompat
                                           ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                           : Qt.rgba(Theme.danger.r, Theme.danger.g, Theme.danger.b, 0.15)
                                return busRow.muted ? Theme.chip : Theme.inset
                            }
                            border.width: (root.dragConnectActive && root.dragConnectHoverBus === busRow.index)
                                          || root.flashBusIndex === busRow.index ? 1.5 : 0
                            border.color: root.flashBusIndex === busRow.index
                                          ? (root.flashBusOk ? Theme.success : Theme.danger)
                                          : root.dragConnectCompat ? Theme.accent : Theme.danger
                            opacity: busRow.muted ? 0.7 : 1
                            Behavior on opacity { NumberAnimation { duration: 120 } }

                            // Right-click: Edit / Duplicate / Delete.
                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.RightButton
                                cursorShape: Qt.ArrowCursor
                                onClicked: (mouse) => {
                                    rowMenu.openAt(busRow, mouse.x, mouse.y, root.Window.contentItem)
                                    rowMenu.rowKind = "bus"
                                    rowMenu.rowIndex = busRow.index
                                    rowMenu.rowName = busRow.name
                                }
                            }

                            Pill {
                                x: 12; y: 8
                                text: busRow.typeLabel
                                baseColor: busRow.typeColor
                                lightColor: busRow.typeColor
                                tint: true
                                tintAlpha: 0.18
                                fontSize: 9
                            }

                            Text {
                                x: 12; y: 30
                                width: board.busColW - 90
                                text: busRow.name
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textSm
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }

                            // No LIVE pill (the wires and the sources feeding the bus show it); a muted bus
                            // says so, next to its source count.
                            Text {
                                id: busSrcCount
                                anchors.right: parent.right
                                anchors.rightMargin: 12
                                anchors.top: parent.top
                                anchors.topMargin: 10
                                text: busRow.srcCount + qsTr(" src")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                            }
                            Text {
                                anchors.right: busSrcCount.left
                                anchors.rightMargin: 10
                                anchors.top: parent.top
                                anchors.topMargin: 10
                                visible: busRow.muted
                                text: qsTr("MUTED")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                                font.weight: Font.DemiBold
                                font.letterSpacing: 0.6
                            }

                            // WHAT LEAVES THE BUS, left and right, after each source's own level and sides here and
                            // the bus's fader. Every bus can carry sound: a video source's goes out through its bus too.
                            SourceMeter {
                                objectName: "selfTestBusRowMeter_" + busRow.index
                                x: 12
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 5
                                width: board.busColW - 60
                                channels: root.busChannels(busRow.index)
                                levels: {
                                    void root.modelsRev
                                    return SoundLevels.busLevels(root.audioMeterList, busRow.index)
                                }
                            }
                            InViewProbe {
                                id: busRowProbe
                                target: busRow
                                onInViewChanged: root.setRowInView("bus", busRow.index, busRowProbe.inView)
                            }

                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 8
                                text: qsTr("Edit")
                                color: Theme.accentLight
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                                font.weight: Font.Medium

                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -6
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.openEditBus(busRow.index)
                                }
                            }

                            PortDot {
                                id: busAudioPortDot
                                objectName: "selfTestBusAudioPort_" + busRow.index
                                anchors.left: parent.left
                                anchors.leftMargin: -4
                                anchors.verticalCenter: parent.verticalCenter
                                accent: Theme.success
                                alwaysColored: true
                                onConnectStarted: (x, y) => root.startDragConnectFromBus("audio", busRow.index, x, y)
                                onConnectMoved: (x, y) => root.updateDragConnect(x, y)
                                onConnectFinished: (x, y) => root.finishDragConnectFromBus("audio", busRow.index, x, y)
                            }
                            PortDot {
                                id: busVideoPortDot
                                objectName: "selfTestBusVideoPort_" + busRow.index
                                visible: busRow.type !== "audio"
                                anchors.right: parent.right
                                anchors.rightMargin: -4
                                anchors.verticalCenter: parent.verticalCenter
                                accent: Theme.info
                                alwaysColored: true
                                onConnectStarted: (x, y) => root.startDragConnectFromBus("video", busRow.index, x, y)
                                onConnectMoved: (x, y) => root.updateDragConnect(x, y)
                                onConnectFinished: (x, y) => root.finishDragConnectFromBus("video", busRow.index, x, y)
                            }
                        }
                    }
                }

                // ---- Video Sources column ----
                Column {
                    x: board.videoX
                    y: 0
                    width: board.colW
                    spacing: board.rowGap

                    Item {
                        width: board.colW
                        height: board.headerBoxH

                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.radiusMd
                            color: Theme.inset
                            border.width: 1
                            border.color: Theme.border
                        }

                        Column {
                            anchors.left: parent.left
                            anchors.leftMargin: 14
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Text {
                                text: qsTr("VIDEO SOURCES")
                                color: Theme.textSecondary
                                font.family: Theme.fontFamily
                                font.pixelSize: 12
                                font.weight: Font.Bold
                            }
                        }

                        AppButton {
                            objectName: "selfTestAvAddVideo"
                            anchors.right: parent.right
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            text: "+"
                            fontSize: 20
                            variant: "ghost"
                            horizontalPadding: Theme.space3
                            onClicked: root.openAddSource("video")
                        }
                    }

                    Repeater {
                        id: videoCards
                        model: VideoSourceListModel

                        delegate: Rectangle {
                            id: vidRow
                            SelectableRow { selection: avPicks; key: "video:" + vidRow.index; orderedKeys: () => root.avKeys("video") }
                            required property int index
                            required property string name
                            required property string sublabel
                            required property string kind
                            required property bool muted
                            required property real level

                            readonly property bool hasAudio: vidRow.kind === "media"
                                                             || vidRow.kind === "ndi"
                            readonly property url liveThumb:
                                vidThumb.liveCam && vidThumb.activeTapLabel === vidRow.sublabel
                                ? "image://videopreview/" + encodeURIComponent(vidRow.sublabel)
                                  + "?n=" + vidThumb.thumbNonce : ""

                            // Delivering frames right now (a live thumbnail), or a media row that is not
                            // paused — what the wire into the bus reads to decide whether to animate.
                            readonly property bool feedLive: !vidRow.muted
                                && (vidRow.kind === "media" || vidThumb.thumbLive)
                            onFeedLiveChanged: root.setVideoLive(vidRow.index, vidRow.feedLive)
                            Component.onCompleted: root.setVideoLive(vidRow.index, vidRow.feedLive)
                            Component.onDestruction: root.setVideoLive(vidRow.index, false)

                            width: board.vidColW
                            height: board.vidRowH
                            radius: Theme.radiusMd
                            color: root.sourceDragHover("video", vidRow.index)
                                   ? (root.dragConnectCompat
                                      ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                                      : Qt.rgba(Theme.danger.r, Theme.danger.g, Theme.danger.b, 0.15))
                                   : Theme.inset
                            border.width: (root.sourceDragHover("video", vidRow.index)
                                           || root.sourceFlashOn("video", vidRow.index)) ? 1.5 : 0
                            border.color: root.sourceFlashOn("video", vidRow.index)
                                          ? (root.flashSourceOk ? Theme.success : Theme.danger)
                                          : root.dragConnectCompat ? Theme.accent : Theme.danger

                            // Right-click: Edit / Duplicate / Delete.
                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.RightButton
                                cursorShape: Qt.ArrowCursor
                                onClicked: (mouse) => {
                                    rowMenu.openAt(vidRow, mouse.x, mouse.y, root.Window.contentItem)
                                    rowMenu.rowKind = "video"
                                    rowMenu.rowIndex = vidRow.index
                                    rowMenu.rowName = vidRow.name
                                }
                            }

                            StatusDot {
                                x: 12; y: 14
                                width: 8; height: 8
                                status: {
                                    Deps.on(root.modelsRev)
                                    Deps.on(SourceHealth.rev)
                                    return SourceHealth.source(vidRow.sublabel, vidRow.kind)
                                }
                            }

                            Text {
                                x: 28; y: 12
                                width: vidThumb.x - 28 - 12
                                text: vidRow.name
                                color: Theme.textPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textSm
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                            }

                            Text {
                                x: 28; y: 30
                                width: vidThumb.x - 28 - 12
                                visible: vidRow.sublabel !== ""
                                text: vidRow.sublabel
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                                elide: Text.ElideRight
                            }

Text {
                                anchors.right: vidThumb.left
                                anchors.rightMargin: 14
                                anchors.top: parent.top
                                anchors.topMargin: 10
                                // A paused camera/screen, or a muted media/NDI row — only the exception shows.
                                visible: vidRow.muted
                                text: vidRow.hasAudio ? qsTr("MUTED") : qsTr("PAUSED")
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                                font.weight: Font.DemiBold
                                font.letterSpacing: 0.6
                            }

                            SourceMeter {
                                objectName: "selfTestVideoRowMeter_" + vidRow.index
                                x: 28
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 11
                                // Stop short of the Edit link's hover area.
                                width: vidRow.width - 28 - 44
                                channels: root.videoChannels(vidRow.index)
                                levels: {
                                    void root.audioMeterList
                                    return root.videoChannelLevels(vidRow.index, vidRow.sublabel,
                                                                   vidRow.kind, vidRow.muted, vidRow.level)
                                }
                                fillColor: Theme.info
                            }

                            // ---- Preview thumb — every video source has
                            Rectangle {
                                id: vidThumb
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                anchors.top: parent.top
                                anchors.topMargin: 8
                                height: 34
                                width: Math.round(height * 16 / 9)
                                radius: Theme.radiusSm
                                color: Theme.windowBg
                                border.width: 1
                                border.color: Theme.border
                                clip: true
                                InViewProbe {
                                    id: vidProbe
                                    target: vidThumb
                                    onInViewChanged: {
                                        root.setRowInView("video", vidRow.index, vidProbe.inView)
                                        vidThumb.recomputeLiveCam()
                                    }
                                }

                                Image {
                                    id: frameImg
                                    anchors.fill: parent
                                    source: vidRow.liveThumb
                                    visible: (vidRow.kind === "camera" || vidRow.kind === "screen"
                                              || vidRow.kind === "ndi")
                                             && status === Image.Ready && sourceSize.width > 1
                                             && (vidRow.kind === "ndi" || !vidRow.muted)
                                    fillMode: vidRow.kind === "screen" ? Image.PreserveAspectFit
                                                                       : Image.PreserveAspectCrop
                                    cache: false
                                }
                                // WHETHER THIS ROW HOLDS A LIVE TAP. It used to be a binding over the row's kind,
                                // sublabel, mute, the platform capabilities and the in-view probe, and QML kept
                                // reporting "Binding loop detected for property liveCam": the probe's change
                                // handler, the tap start and the model's own change signals all read it back
                                // while it was being re-evaluated. A plain property that is recomputed
                                // explicitly (below) on exactly those changes cannot loop.
                                property bool liveCam: false
                                function recomputeLiveCam() {
                                    const kind = vidRow.kind
                                    const caps = EngineBridge.platformCapabilities
                                    const want = (kind === "camera" || kind === "screen" || kind === "ndi")
                                        && vidRow.sublabel !== ""
                                        && (kind === "ndi"
                                            || (kind === "camera" && caps.videoCapture === true)
                                            || (kind === "screen" && caps.screenCapture === true))
                                        && (kind === "ndi" || !vidRow.muted)
                                        && vidProbe.inView
                                    if (vidThumb.liveCam !== want)
                                        vidThumb.liveCam = want
                                }
                                readonly property bool thumbLive:
                                    frameImg.status === Image.Ready && frameImg.sourceSize.width > 1
                                readonly property string tapFailure: {
                                    Deps.on(vidThumb.thumbNonce)
                                    if (!vidThumb.liveCam || vidThumb.thumbLive)
                                        return ""
                                    return EngineBridge.previewFailure(vidRow.sublabel)
                                }
                                property int thumbNonce: 0
                                property string activeTapLabel: ""
                                property string activeTapKind: ""
                                function syncTap() {
                                    const want = vidThumb.liveCam ? vidRow.sublabel : ""
                                    if (want === activeTapLabel)
                                        return
                                    const old = activeTapLabel
                                    const oldKind = activeTapKind
                                    if (old !== "") {
                                        if (oldKind === "screen")
                                            EngineBridge.stopScreenPreview(old, "board")
                                        else if (oldKind === "ndi")
                                            EngineBridge.stopNdiPreview(old, "board")
                                        else
                                            EngineBridge.stopVideoPreview(old, "board")
                                    }
                                    activeTapLabel = ""
                                    activeTapKind = ""
                                    if (want === "") return

                                    let accepted = false
                                    if (vidRow.kind === "screen")
                                        accepted = EngineBridge.startScreenPreview(want, "board")
                                    else if (vidRow.kind === "ndi")
                                        accepted = EngineBridge.startNdiPreview(want, "board")
                                    else
                                        accepted = EngineBridge.startVideoPreview(want, "", "board")
                                    // Screen rosters can still be loading on first entry.
                                    // Leave the request unclaimed so devicesChanged can retry.
                                    if (accepted) {
                                        activeTapLabel = want
                                        activeTapKind = vidRow.kind
                                    }
                                }
                                Connections {
                                    target: EngineBridge
                                    function onDevicesChanged() {
                                        vidThumb.recomputeLiveCam()   // the capabilities arrive with the device roster
                                        Qt.callLater(vidThumb.syncTap)
                                    }
                                }
                                Timer {
                                    interval: 125   // 8 fps thumbnail pump
                                    repeat: true
                                    running: vidThumb.liveCam && root.visible
                                    onTriggered: vidThumb.thumbNonce++
                                }
                                Component.onCompleted: {
                                    vidThumb.recomputeLiveCam()
                                    vidThumb.syncTap()
                                }
                                onLiveCamChanged: vidThumb.syncTap()
                                // kind / sublabel / muted live on the delegate (vidRow), not on this
                                // Rectangle — observe them explicitly.
                                Connections {
                                    target: vidRow
                                    function onKindChanged() { vidThumb.recomputeLiveCam() }
                                    function onSublabelChanged() {
                                        vidThumb.recomputeLiveCam()
                                        Qt.callLater(vidThumb.syncTap)   // a re-pointed row keeps liveCam but changes its tap
                                    }
                                    function onMutedChanged() { vidThumb.recomputeLiveCam() }
                                }

                                // Camera — a lens ring + center dot (warm-up only).
                                Item {
                                    anchors.centerIn: parent
                                    visible: vidRow.kind === "camera" && !vidThumb.thumbLive
                                             && vidThumb.tapFailure === ""

                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 18; height: 18; radius: 9
                                        color: "transparent"
                                        border.width: 1.6
                                        border.color: Theme.textMuted
                                    }
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 6; height: 6; radius: 3
                                        color: Theme.textMuted
                                    }
                                }

                                Item {
                                    anchors.centerIn: parent
                                    visible: vidRow.kind === "ndi" && !vidThumb.thumbLive

                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 5; height: 5; radius: 2.5
                                        color: Theme.textMuted
                                    }
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 16; height: 16; radius: 8
                                        color: "transparent"
                                        border.width: 1.4
                                        border.color: Theme.textMuted
                                    }
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 26; height: 26; radius: 13
                                        color: "transparent"
                                        border.width: 1.2
                                        border.color: Theme.textMuted
                                    }
                                }

                                Item {
                                    anchors.centerIn: parent
                                    width: 22; height: 16
                                    visible: vidRow.kind === "screen" && !vidThumb.thumbLive
                                             && vidThumb.tapFailure === ""

                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        anchors.top: parent.top
                                        width: 22; height: 14; radius: 2
                                        color: "transparent"
                                        border.width: 1.6
                                        border.color: Theme.textMuted
                                    }
                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        anchors.bottom: parent.bottom
                                        width: 10; height: 2; radius: 1
                                        color: Theme.textMuted
                                    }
                                }

                                Item {
                                    anchors.centerIn: parent
                                    visible: vidThumb.tapFailure !== ""
                                    width: 22; height: 22

                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 22; height: 22; radius: 11
                                        color: Qt.rgba(1, 0.42, 0.38, 0.10)
                                        border.width: 1
                                        border.color: Qt.rgba(1, 0.42, 0.38, 0.28)
                                    }
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 18; height: 2
                                        rotation: 45
                                        radius: 1
                                        color: Theme.dangerLight
                                    }
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 3
                                    width: parent.width - 8
                                    visible: vidThumb.tapFailure !== ""
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                    text: qsTr("preview failed — %1").arg(vidThumb.tapFailure)
                                    color: Theme.textSecondary
                                    font.family: Theme.fontFamily; font.pixelSize: 8
                                }
                                // Media — the file's own picture (the same engine-made thumbnail the Media pane
                                // shows: a frame from the video / the still itself), loaded off the interface thread
                                // and only while the row is on screen. The play triangle below is what a file with no
                                // picture yet (still being made, or unreadable) shows.
                                Image {
                                    id: mediaImg
                                    anchors.fill: parent
                                    asynchronous: true
                                    cache: true
                                    fillMode: Image.PreserveAspectCrop
                                    source: vidRow.kind === "media" && vidRow.sublabel !== "" && vidProbe.inView
                                            && !EngineBridge.isLink(vidRow.sublabel)
                                            ? "image://mediathumb/250/-1/" + encodeURIComponent(vidRow.sublabel) : ""
                                    // The provider answers "no picture" with a 1x1 transparent image.
                                    visible: vidRow.kind === "media" && status === Image.Ready && sourceSize.width > 1
                                }
                                // Media with no picture — a play triangle (Shapes is already imported for the
                                // connector lines).
                                Shape {
                                    anchors.centerIn: parent
                                    visible: vidRow.kind === "media" && !mediaImg.visible
                                    width: 14; height: 16
                                    preferredRendererType: Shape.CurveRenderer

                                    ShapePath {
                                        fillColor: Theme.textMuted
                                        strokeColor: "transparent"
                                        startX: 0; startY: 0
                                        PathLine { x: 0; y: 16 }
                                        PathLine { x: 14; y: 8 }
                                        PathLine { x: 0; y: 0 }
                                    }
                                }
                            }

                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 6
                                text: qsTr("Edit")
                                color: Theme.accentLight
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.textXs
                                font.weight: Font.Medium

                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -6
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.openEditVideo(vidRow.index)
                                }
                            }

                            PortDot {
                                id: vidPortDot
                                objectName: "selfTestVideoPort_" + vidRow.index
                                anchors.left: parent.left
                                anchors.leftMargin: -4
                                anchors.verticalCenter: parent.verticalCenter
                                accent: Theme.info
                                dragActive: root.dragConnectActive && root.dragConnectFrom === "video"
                                            && root.dragConnectIndex === vidRow.index
                                onConnectStarted: (x, y) => root.startDragConnect("video", vidRow.index, x, y)
                                onConnectMoved: (x, y) => root.updateDragConnect(x, y)
                                onConnectFinished: (x, y) => root.finishDragConnect("video", vidRow.index, x, y)
                            }
                        }
                    }
                }

                // ---- Drag-connect ghost line ----
                Shape {
                    visible: root.dragConnectActive
                    anchors.fill: parent
                    z: 10
                    preferredRendererType: Shape.CurveRenderer

                    ShapePath {
                        strokeColor: {
                            const over = root.dragConnectFromBus >= 0
                                       ? root.dragConnectHoverSource >= 0
                                       : root.dragConnectHoverBus >= 0
                            if (!over)
                                return Theme.textMuted
                            return root.dragConnectCompat ? Theme.success : Theme.danger
                        }
                        strokeWidth: 2
                        strokeStyle: ShapePath.DashLine
                        dashPattern: [ 4, 4 ]
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap
                        startX: root.dragConnectStart.x
                        startY: root.dragConnectStart.y
                        PathCubic {
                            x: root.dragConnectPos.x
                            y: root.dragConnectPos.y
                            control1X: root.dragConnectStart.x + (root.dragConnectPos.x - root.dragConnectStart.x) * 0.5
                            control1Y: root.dragConnectStart.y
                            control2X: root.dragConnectStart.x + (root.dragConnectPos.x - root.dragConnectStart.x) * 0.5
                            control2Y: root.dragConnectPos.y
                        }
                    }
                }
            }
        }
        MarqueeSelect {
            flickable: flick
            selection: avPicks
            container: board
            enabled: !root.dragConnectActive   // a wire being drawn owns the pointer
        }
    }

    AppScrollBar {
        x: parent.width - (Theme.space6 + Theme.space2 + width) / 2
        y: canvas.y
        height: canvas.height
        flickable: flick
    }

    // ---- MULTI-SELECTION across the board (box drag on blank space, Ctrl+click, Shift+click) -----------
    // Keys are "<kind>:<row>" (audio / bus / video), so one box can take rows from every column. Rows are
    // removed by number, bottom first in each column, so the rows still to go never shift.
    SelectionModel { id: avPicks; name: qsTr("Selected sources and buses") }
    // A row added or removed renumbers the rows after it: the selection starts again. (Not on every data
    // change — the meters move the rows' levels many times a second.)
    ModelWatch { model: AudioInputListModel; onRowsMoved: avPicks.clear() }
    ModelWatch { model: VideoSourceListModel; onRowsMoved: avPicks.clear() }
    ModelWatch { model: BusListModel; onRowsMoved: avPicks.clear() }
    function avKeys(kind) {
        const n = kind === "audio" ? AudioInputListModel.rowCount()
                : kind === "video" ? VideoSourceListModel.rowCount() : BusListModel.rowCount()
        const out = []
        for (let i = 0; i < n; ++i)
            out.push(kind + ":" + i)
        return out
    }
    function avPicked(kind) {
        return avPicks.keys.filter((k) => k.startsWith(kind + ":"))
            .map((k) => Number(k.slice(kind.length + 1)))
            .sort((a, b) => b - a)   // bottom first
    }
    SelectionBar {
        selection: avPicks
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 16
        actions: [
            { id: "mute", label: qsTr("Mute") },
            { id: "unmute", label: qsTr("Unmute") },
            { id: "duplicate", label: qsTr("Duplicate") },
            { id: "delete", label: qsTr("Delete"), danger: true }
        ]
        onTriggered: (id) => {
            const audio = root.avPicked("audio"), video = root.avPicked("video"), buses = root.avPicked("bus")
            if (id === "mute" || id === "unmute") {
                const on = id === "mute"
                for (const i of audio) AudioInputListModel.setMuted(i, on)
                for (const i of video) VideoSourceListModel.setMuted(i, on)
                for (const i of buses) BusListModel.setMuted(i, on)
            } else if (id === "duplicate") {
                for (const i of audio) AudioInputListModel.duplicateInput(i)
                for (const i of video) VideoSourceListModel.duplicateSource(i)
                for (const i of buses) BusListModel.duplicateBus(i)
                avPicks.clear()
            } else if (id === "delete") {
                avDeleteConfirm.audio = audio
                avDeleteConfirm.video = video
                avDeleteConfirm.buses = buses
                avDeleteConfirm.open()
            }
        }
    }
    ConfirmDialog {
        id: avDeleteConfirm
        property var audio: []
        property var video: []
        property var buses: []
        title: qsTr("Delete %n item(s)?", "", avDeleteConfirm.audio.length + avDeleteConfirm.video.length + avDeleteConfirm.buses.length)
        message: qsTr("They are removed from the routing board; anything routed through a deleted bus stops flowing.")
        confirmLabel: qsTr("Delete")
        onConfirmed: {
            // Buses first (routes into them go with them), then the sources, each bottom first.
            for (const i of avDeleteConfirm.buses) BusListModel.deleteBus(i)
            for (const i of avDeleteConfirm.audio) root.removeAudioFixingRoutes(i)
            for (const i of avDeleteConfirm.video) root.removeVideoFixingRoutes(i)
            avPicks.clear()
            avDeleteConfirm.close()
        }
        onDismissed: avDeleteConfirm.close()
    }

    // ---- Row context menu — one shared instance, retargeted per right-
    MenuCatcher {
        menu: rowMenu
    }

    DropdownPanel {
        id: rowMenu
        z: 50
        visible: false
        // "audio" | "video" | "bus" — set by the invoking card.
        property string rowKind: ""
        property int rowIndex: -1
        property string rowName: ""

        model: [
            { label: qsTr("Edit") },
            { label: qsTr("Duplicate") },
            { divider: true },
            { label: qsTr("Delete"), danger: true }
        ]
        onItemActivated: (label) => {
            const idx = rowMenu.rowIndex
            switch (label) {
            case qsTr("Edit"):
                if (rowMenu.rowKind === "audio") root.openEditAudio(idx)
                else if (rowMenu.rowKind === "video") root.openEditVideo(idx)
                else if (rowMenu.rowKind === "bus") root.openEditBus(idx)
                break
            case qsTr("Duplicate"):
                if (rowMenu.rowKind === "audio") AudioInputListModel.duplicateInput(idx)
                else if (rowMenu.rowKind === "video") VideoSourceListModel.duplicateSource(idx)
                else if (rowMenu.rowKind === "bus") BusListModel.duplicateBus(idx)
                break
            case qsTr("Delete"):
                root.requestDelete(rowMenu.rowKind, idx, rowMenu.rowName)
                break
            }
            rowMenu.visible = false
        }
    }

    // ---- Windows has the camera or microphone switched off ----------------
    // The only permission is the operating system's: opening a device is what makes Windows ask, where it can. This
    // is for a pick it has already refused, which would otherwise just look like a dead camera or microphone.
    readonly property string pickedCapture: {
        if (root.addSourceShown && root.addSourceSublabel !== "") {
            if (root.addSourceType === "video" && root.addSourceKind === "camera")
                return "camera:" + root.addSourceSublabel
            if (root.addSourceType === "audio" && root.addSourceKind === "device")
                return "microphone:" + root.addSourceSublabel
        }
        if (root.editVideoIndex >= 0 && root.editVideoKind === "camera" && root.editVideoSublabel !== "")
            return "camera:" + root.editVideoSublabel
        if (root.editAudioIndex >= 0 && root.editAudioKind === "device" && root.editAudioSublabel !== "")
            return "microphone:" + root.editAudioSublabel
        return ""
    }
    property string blockedCapture: ""    // "" | "camera" | "microphone": the popup is up
    onPickedCaptureChanged: {
        const kind = root.pickedCapture.split(":")[0]
        root.blockedCapture = kind !== "" && EngineBridge.captureBlocked(kind) ? kind : ""
    }
    ConfirmDialog {
        id: captureBlockedDialog
        objectName: "captureBlockedDialog"
        shown: root.blockedCapture !== ""
        title: root.blockedCapture === "camera" ? qsTr("Windows is blocking the camera")
                                                : qsTr("Windows is blocking the microphone")
        message: root.blockedCapture === "camera"
            ? qsTr("VGR Presenter cannot use a camera until Windows allows it. In the page that opens, turn on Camera access and \u201CLet desktop apps access your camera\u201D, then pick the camera again.")
            : qsTr("VGR Presenter cannot use a microphone until Windows allows it. In the page that opens, turn on Microphone access and \u201CLet desktop apps access your microphone\u201D, then pick the microphone again.")
        confirmLabel: qsTr("Open Windows settings")
        cancelLabel: qsTr("Not now")
        confirmVariant: "primary"
        onConfirmed: {
            Qt.openUrlExternally(root.blockedCapture === "camera" ? "ms-settings:privacy-webcam"
                                                                  : "ms-settings:privacy-microphone")
            root.blockedCapture = ""
        }
        onDismissed: root.blockedCapture = ""
    }

    // ---- Delete confirm — one dialog serves all three columns.
    ConfirmDialog {
        id: rowDeleteDialog
        // Sits over an open source/bus editor when Delete is pressed there.
        z: 30010
        shown: root.deleteTargetIndex >= 0
        title: root.deleteTargetType === "bus" ? qsTr("Delete bus?")
             : root.deleteTargetType === "video" ? qsTr("Delete source?")
             : qsTr("Delete input?")
        message: root.deleteTargetIndex < 0 ? ""
             : qsTr("\u201C%1\u201D will be removed%2.").arg(root.deleteTargetName)
               .arg(root.deleteTargetType === "bus"
                    ? qsTr(" — anything routed into it stops flowing")
                    : qsTr(" from the routing board"))
        confirmLabel: qsTr("Delete")
        onConfirmed: root.confirmDelete()
        onDismissed: root.deleteTargetIndex = -1
    }

    // ---- The Kind row, on the form's label rail ---------------------------
    component KindRailRow: Item {
        id: kindRow
        // Which chip is lit, and the roster of {"key", "label"} choices.
        required property string current
        required property var choices
        signal picked(string key)
        // The label the other fields in these dialogs use for this row.
        property string label: qsTr("Kind")
        property string railLabel: label

        width: parent ? parent.width : 0
        height: 26

        Text {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: kindRow.railLabel
            color: Theme.textSecondary
            font.family: Theme.fontFamily
            font.pixelSize: Theme.textSm
        }

        Row {
            anchors.left: parent.left
            anchors.leftMargin: 76
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.space2

            Repeater {
                model: kindRow.choices

                delegate: SelectableChip {
                    required property var modelData
                    label: modelData.label
                    selected: kindRow.current === modelData.key
                    onPicked: kindRow.picked(modelData.key)
                }
            }
        }
    }

    // ---- Edit Audio Input dialog ----
    ModalCard {
        id: editAudioDialog
        objectName: "selfTestEditAudioDialog"
        shown: root.editAudioIndex >= 0
        title: qsTr("Edit audio input")
        subtitle: qsTr("Where the sound comes from, its level, and the effects on it.")
        cardWidth: 640
        saveText: qsTr("Save Changes")
        onCancelled: {
            root.editAudioIndex = -1
            root.syncAudioMeters()
        }
        onAccepted: root.saveEditAudio()

        FormSection {
            width: parent.width
            title: qsTr("Input")

            Column {
                width: parent.width
                spacing: Theme.space4

                KindRailRow {
                    width: parent.width
                    current: root.editAudioKind
                    choices: root.audioKinds || []
                    onPicked: (key) => {
                        const buf = Object.assign({}, root.editAudioSublabelByKind || ({}))
                        buf[root.editAudioKind] = root.editAudioSublabel
                        root.editAudioSublabelByKind = buf
                        root.editAudioKind = key
                        root.editAudioSublabel = buf[key] !== undefined ? buf[key] : ""
                    }
                }

                NdiRuntimeNotice {
                    width: parent.width
                    active: root.editAudioKind === "ndi"
                }

                ProAudioForm {
                    width: parent.width
                    nameText: root.editAudioName
                    onNameEdited: (t) => root.editAudioName = t
                    sourceLabel: qsTr("Source")
                    sourceValue: root.editAudioSublabel
                    sourceOptions: root.audioSourceOptions(root.editAudioKind)
                    sourceIsLink: root.editAudioKind === "link"
                    linkNote: root.linkNote
                    linkNoteIsProblem: root.linkNoteIsProblem
                    onLinkTyped: (t) => root.typeLink("editAudio", t)
                    onSourcePicked: (v) => {
                        root.editAudioSublabel = root.resolveAudioSourcePick(v, root.editAudioSublabel, "editAudio")
                    }
                    delayMs: root.editAudioDelayMs
                    volume: root.editAudioLevel
                    muted: root.editAudioMuted
                    channels: root.editAudioEffectiveChannels
                    // Read shared meter telemetry only when Media has already
                    // opened a tap for this device. Settings never starts one.
                    meterLevels: root.audioMeterLevels
                    meterLayout: root.audioMeterLayout
                    // Per-channel gain knobs read the model row; a moved knob
                    // writes straight through (persisted, debounced).
                    gainFor: function(i) {
                        return root.editAudioGains.length > i ? root.editAudioGains[i] : 1.0
                    }
                    channelTrimFor: function(i) {
                        return AudioInputListModel.channelTrim(root.editAudioIndex, i)
                    }
                    onChannelGainEdited: (i, g) => {
                        AudioInputListModel.setChannelGain(root.editAudioIndex, i, g)
                        root.rememberEditAudioGain(i, g)
                    }
                    channelOnFor: function(i) {
                        void root.modelsRev
                        return !Db.isChannelOff(AudioInputListModel.channelGain(root.editAudioIndex, i))
                    }
                    onChannelToggled: (i, on, gain) => {
                        AudioInputListModel.setChannelGain(root.editAudioIndex, i, gain)
                        root.rememberEditAudioGain(i, gain)
                    }
                    onDelayEdited: (ms) => root.editAudioDelayMs = ms
                    onVolumeEdited: (v) => root.editAudioLevel = v
                    onChannelsEdited: (n) => root.editAudioChannels = n
                    onRoutingClicked: {
                        // Edit: load straight off the model row.
                        const rt = AudioInputListModel.getRouting(root.editAudioIndex)
                        routingModalFor = "edit"
                        routingModal.showPatch = true
                        routingModal.sourceChannels = root.editAudioEffectiveChannels === 1 ? 1 : 2
                        routingModal.matrix = AudioInputListModel.channelMatrix(root.editAudioIndex)
                        routingModal.channelCount = root.editAudioEffectiveChannels
                        routingModal.inputName = root.editAudioName
                        routingModal.autoRoute = rt.auto !== undefined ? rt.auto : false
                        const map = {}
                        const lists = rt.routes !== undefined ? rt.routes : []
                        for (let c = 0; c < lists.length; c++) map[c] = lists[c]
                        routingModal.routes = map
                        routingModal.open()
                    }
                }
            }
        }

        FormSection {
            width: parent.width

            AudioEffectsPanel {
                id: editFxPanel
                width: parent.width
                effects: root.editAudioEffects
                selectedKey: root.editAudioSelectedEffect
                // A selection grows the panel below the fold — scroll the just-
                // opened editor into view, or "nothing happened" is the read.
                onEffectSelected: (key) => {
                    root.editAudioSelectedEffect = key
                    if (key !== "") editAudioDialog.revealItem(editFxPanel)
                }
                onEffectToggled: (key, enabled) => {
                    if (root.editAudioIndex < 0) return
                    AudioInputListModel.setEffectEnabled(root.editAudioIndex, key, enabled)
                }
                onEffectValueMoved: (key, v) => {
                    if (root.editAudioIndex < 0) return
                    AudioInputListModel.setEffectValue(root.editAudioIndex, key, v)
                }
                onEqBandMoved: (slot, gainDb) => {
                    if (root.editAudioIndex < 0) return
                    AudioInputListModel.setEqBand(root.editAudioIndex, slot, gainDb)
                }
            }
        }

        Row {
            width: parent.width
            AppButton {
                text: qsTr("Delete Input")
                variant: "danger"
                onClicked: {
                    root.removeAudioFixingRoutes(root.editAudioIndex)
                    root.editAudioIndex = -1
                    root.syncAudioMeters()   // release the deleted row's hold
                }
            }
        }
    }

    // ---- Edit Video Source dialog ----
    ModalCard {
        id: editVideoDialog
        objectName: "selfTestEditVideoDialog"
        shown: root.editVideoIndex >= 0
        title: qsTr("Edit video source")
        subtitle: qsTr("Where the picture comes from, and what it looks like.")
        cardWidth: 640
        saveText: qsTr("Save Changes")
        onCancelled: {
            // An NDI size / rate tried in the preview was applied at once: put the saved one back.
            if (root.editVideoKind === "ndi" && root.editVideoIndex >= 0) {
                const saved = VideoSourceListModel.getSource(root.editVideoIndex)
                EngineBridge.setNdiMode(root.editVideoSublabel,
                                        saved && saved.mode !== undefined ? String(saved.mode) : "")
            }
            root.editVideoIndex = -1
        }
        onAccepted: root.saveEditVideo()

        FormSection {
            width: parent.width
            title: qsTr("Input")
            bodySpacing: Theme.space4

            KindRailRow {
                width: parent.width
                current: root.editVideoKind
                choices: root.videoKinds || []
                onPicked: (key) => {
                    // Remember this kind's pick, restore the new kind's last one —
                    // see editAudioSublabelByKind.
                    const buf = Object.assign({}, root.editVideoSublabelByKind || ({}))
                    buf[root.editVideoKind] = root.editVideoSublabel
                    root.editVideoSublabelByKind = buf
                    root.editVideoKind = key
                    root.editVideoSublabel = buf[key] !== undefined ? buf[key] : ""
                    root.editVideoMode = ""
                }
            }

            NdiRuntimeNotice {
                width: parent.width
                active: root.editVideoKind === "ndi"
            }

            ProAudioForm {
                width: parent.width
                nameText: root.editVideoName
                onNameEdited: (t) => root.editVideoName = t
                sourceLabel: qsTr("Source")
                sourceValue: root.editVideoSublabel
                sourceOptions: root.videoSourceOptions(root.editVideoKind)
                sourceIsLink: root.editVideoKind === "link"
                linkNote: root.linkNote
                linkNoteIsProblem: root.linkNoteIsProblem
                onLinkTyped: (t) => root.typeLink("editVideo", t)
                onSourcePicked: (v) => {
                    root.editVideoSublabel = root.resolveVideoSourcePick(v, root.editVideoSublabel, "editVideo")
                    root.editVideoMode = ""
                }
                // A video row has no latency stepper, and only Media/NDI kinds
                // carry audio (see the gate).
                showDelay: false
                showVolume: root.videoKindHasAudio(root.editVideoKind)
                showChannels: root.videoKindHasAudio(root.editVideoKind)
                percentVolume: root.storedKind(root.editVideoKind) === "media"
                volume: root.editVideoLevel
                muted: root.editVideoMuted
                channels: 2
                // (at full level: the form applies the fader to these itself)
                meterLevels: {
                    void root.audioMeterList
                    void root.modelsRev
                    // The source's own channels as sent: the form applies its fader and knobs itself.
                    return root.videoLiveLevels(root.editVideoSublabel, root.editVideoKind,
                                                root.editVideoMuted, 100)
                }
                meterLayout: root.meterLayoutFor(root.editVideoSublabel, "stereo")
                // Routing… = the source's channel matrix (a video source is routed to buses whole, so no Patch).
                onRoutingClicked: {
                    if (root.editVideoIndex < 0)
                        return
                    root.routingModalFor = "editVideo"
                    routingModal.inputName = root.editVideoName
                    routingModal.showPatch = false
                    routingModal.channelCount = 2
                    routingModal.sourceChannels =
                        root.meterLayoutFor(root.editVideoSublabel, "stereo") === "mono" ? 1 : 2
                    routingModal.matrix = VideoSourceListModel.channelMatrix(root.editVideoIndex)
                    routingModal.open()
                }
                // ---- the row's channel KNOBS, wired to the model ------------------
                gainFor: function(i) {
                    void root.modelsRev
                    return root.editVideoIndex >= 0
                        ? VideoSourceListModel.channelGain(root.editVideoIndex, i) : 1.0
                }
                // The trim a closed side comes back at — the model's own answer, the
                // same one the card's pill reopens with (models/ChannelTrim.h).
                channelTrimFor: function(i) {
                    void root.modelsRev
                    return VideoSourceListModel.channelTrim(root.editVideoIndex, i)
                }
                // The channel checkbox reads the MODEL (gain 0 ≡ off), so a side
                // closed from the card's L/R pill shows as off here too.
                channelOnFor: function(i) {
                    void root.modelsRev
                    return !Db.isChannelOff(VideoSourceListModel.channelGain(root.editVideoIndex, i))
                }
                onChannelToggled: (i, on, gain) => {
                    if (root.editVideoIndex < 0)
                        return
                    VideoSourceListModel.setChannelGain(root.editVideoIndex, i, gain)
                }
                onChannelGainEdited: (i, g) => {
                    if (root.editVideoIndex < 0)
                        return
                    VideoSourceListModel.setChannelGain(root.editVideoIndex, i, g)
                }
                onVolumeEdited: (v) => root.editVideoLevel = v
                onMutedToggled: root.editVideoMuted = !root.editVideoMuted
            }

            // ---- Preview (the one section audio has no counterpart for)
            VideoPreviewPane {
                width: parent.width
                kind: root.storedKind(root.editVideoKind)
                // Camera/screen/NDI go live (a real tap); media stays decorative.
                previewLabel: root.editVideoKind === "camera" || root.editVideoKind === "screen"
                              || root.editVideoKind === "ndi"
                              ? root.editVideoSublabel : ""
                // A media source plays its file here, at the dialog's volume (see VideoPreviewPane).
                mediaSource: root.meterKind(root.editVideoKind, root.editVideoSublabel) === "media"
                             ? root.editVideoSublabel : ""
                mediaVolume: root.editVideoLevel
                active: editVideoDialog.shown
                muted: root.editVideoMuted
                mode: root.editVideoMode
                modes: root.editVideoKind === "camera"
                       ? root.videoModesFor(root.editVideoSublabel)
                       : root.videoModes
                maxFps: root.editVideoKind === "camera"
                        ? root.videoMaxFpsFor(root.editVideoSublabel) : 0
                onMutedToggled: root.editVideoMuted = !root.editVideoMuted
                onModePicked: (m) => root.editVideoMode = m
            }
        }

        Row {
            width: parent.width
            AppButton {
                text: qsTr("Delete Source")
                variant: "danger"
                onClicked: {
                    root.removeVideoFixingRoutes(root.editVideoIndex)
                    root.editVideoIndex = -1
                }
            }
        }
    }

    // ---- Bus dialog (Add + Edit) ----
    ModalCard {
        id: editBusDialog
        objectName: "selfTestBusDialog"
        shown: root.busDialogOpen
        title: root.busDialogIsAdd ? qsTr("Add bus") : qsTr("Edit bus")
        subtitle: qsTr("A bus gathers sources into one channel you can send to outputs.")
        cardWidth: root.busDialogIsAdd ? 560 : 960
        saveText: root.busDialogIsAdd ? qsTr("Add Bus") : qsTr("Save Changes")
        onCancelled: {
            MixService.revert()
            root.busDialogOpen = false
        }
        onAccepted: root.saveBusDialog()
        // However the card closes, what was set on its sources is saved.
        onShownChanged: if (!editBusDialog.shown) MixService.close()

        SettingsField {
            width: parent.width
            label: qsTr("Name")
            text: root.editBusName
            onTextEdited: (t) => root.editBusName = t
        }

        Column {
            width: parent.width
            spacing: 8
            // A template bus keeps its kind; ordinary buses can be changed to
            // Template and assigned a design below.
            visible: root.busDialogIsAdd || root.editBusOriginalType !== "template"
            SectionLabel { text: qsTr("Type") }
            Grid {
                id: busTypeGrid
                width: parent.width
                columns: 2
                spacing: 10
                Repeater {
                    // A template bus composes a Buses-category design; its
                    // windows are assigned in Edit · Templates.
                    model: [
                        { key: "audio", label: qsTr("Audio"), glyph: "volume2", note: qsTr("Sound only") },
                        { key: "video", label: qsTr("Video"), glyph: "camera", note: qsTr("Picture only") },
                        { key: "both", label: qsTr("Both"), glyph: "layers", note: qsTr("Picture and sound") },
                        { key: "template", label: qsTr("Template"), glyph: "layoutTemplate", note: qsTr("Several windows in a design") }
                    ]
                    delegate: ChoiceCard {
                        id: busTypeCard
                        required property var modelData
                        width: (busTypeGrid.width - busTypeGrid.spacing) / 2
                        glyph: busTypeCard.modelData.glyph
                        title: busTypeCard.modelData.label
                        note: busTypeCard.modelData.note
                        selected: root.editBusType === busTypeCard.modelData.key
                        onPicked: {
                            const key = busTypeCard.modelData.key
                            root.editBusType = key
                            root.editBusTemplateLocked = false
                            if (key === "template")
                                root.editBusTemplateId = root.defaultBusTemplateId()
                        }
                    }
                }
            }
        }

        // ---- TEMPLATE (Add Bus only): a DROPDOWN, wired to the Buses category's
        FormSection {
            width: parent.width
            title: root.busDialogIsAdd ? qsTr("Choose a bus template") : qsTr("Bus template")
            visible: root.editBusType === "template"

            SelectField {
                objectName: "selfTestAvBusTemplateChoice"
                width: parent.width
                showLabel: false
                placeholder: qsTr("Choose a bus template")
                value: root.busTemplateName(root.editBusTemplateId)
                options: root.busTemplates.map((d) => ({ label: String(d.name || ""),
                                                         value: String(d.name || "") }))
                onValuePicked: (label) => {
                    const id = root.busTemplateIdForName(label)
                    if (id !== "")
                        root.editBusTemplateId = id
                    root.editBusTemplateLocked = false
                }
            }

            // What the picked design is: its windows, so the choice says what the bus will compose.
            Text {
                width: parent.width
                readonly property var design: {
                    root.templateRev
                    const all = root.busTemplates
                    for (let i = 0; i < all.length; ++i)
                        if (String(all[i].id) === root.editBusTemplateId)
                            return all[i]
                    return null
                }
                visible: design !== null
                text: design ? qsTr("%n window(s) — each one shows the bus its item names.", "", root.busTemplateWindows(design)) : ""
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textXs
                wrapMode: Text.WordWrap
            }

            Text {
                width: parent.width
                visible: root.busTemplates.length === 0
                text: qsTr("No bus templates yet. Make one in Edit · Templates under Buses: place the bus items that are its windows, then give each window the bus it shows.")
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textXs
                wrapMode: Text.WordWrap
            }

            Text {
                width: parent.width
                visible: root.editBusTemplateLocked
                text: qsTr("Pick a bus template first.")
                color: Theme.dangerLight
                font.family: Theme.fontFamily
                font.pixelSize: Theme.textXs
                wrapMode: Text.WordWrap
            }
        }

        // ---- The bus's own settings, and each source on it with its own (SourceMixPanel) -----
        Component {
            id: busOverall

            Column {
                spacing: Theme.space4

                FormSection {
                    width: parent.width
                    title: qsTr("Master level")

                    ProAudioForm {
                        width: parent.width
                        showNameSource: false
                        showDelay: !root.busDialogIsAdd
                        showChannelSwitches: false
                        nameLabel: qsTr("Master")
                        sourceLabel: qsTr("Sources")
                        sourceValue: qsTr("%1 routed").arg(root.busRoutedAudio().length)
                        sourceOptions: []
                        delayMs: MixService.overallDelayMs
                        onDelayEdited: (ms) => MixService.setDelayMs("", ms)
                        volume: root.editBusLevel
                        muted: root.editBusMuted
                        channels: 2
                        meterLevels: {
                            void root.audioMeterList
                            void root.modelsRev
                            return root.editBusIndex >= 0
                                ? root.busChannelLevels(root.editBusIndex) : [0, 0]
                        }
                        meterLayout: "stereo"
                        channelsEditable: false
                        gainFor: function(i) {
                            void root.modelsRev
                            return 1.0
                        }
                        channelOnFor: function(i) {
                            void root.modelsRev
                            return root.busChannelOpen(root.editBusIndex, i)
                        }
                        onVolumeEdited: (v) => root.editBusLevel = v
                        onMutedToggled: root.editBusMuted = !root.editBusMuted
                    }
                }

                FormSection {
                    id: busEffects
                    width: parent.width
                    visible: !root.busDialogIsAdd

                    property string effectKey: ""

                    AudioEffectsPanel {
                        width: parent.width
                        effects: {
                            Deps.on(MixService.revision)
                            return MixService.effects("")
                        }
                        selectedKey: busEffects.effectKey
                        onEffectSelected: (key) => {
                            busEffects.effectKey = key
                            if (key !== "")
                                editBusDialog.revealItem(busEffects)
                        }
                        onEffectToggled: (key, enabled) => MixService.setEffectEnabled("", key, enabled)
                        onEffectValueMoved: (key, v) => MixService.setEffectValue("", key, v)
                        onEqBandMoved: (slot, gainDb) => MixService.setEqBand("", slot, gainDb)
                    }
                }
            }
        }

        Loader {
            width: parent.width
            active: root.busDialogIsAdd
            visible: active
            sourceComponent: busOverall
        }

        SourceMixPanel {
            id: busMix
            width: parent.width
            visible: !root.busDialogIsAdd
            canDisconnect: true
            overall: root.busDialogIsAdd ? null : busOverall
            onRevealRequested: (item) => editBusDialog.revealItem(item)
            channelInfo: root.sourceChannelInfo(busMix.channelSource)
            onChannelRoutingRequested: (source) => {
                const info = root.sourceChannelInfo(source)
                if (!info)
                    return
                root.routingModalFor = "busSource"
                root.busRoutingSource = source
                routingModal.inputName = info.name
                routingModal.showPatch = false
                routingModal.channelCount = info.count
                routingModal.sourceChannels = info.layout === "mono" || info.count === 1 ? 1 : 2
                routingModal.matrix = MixService.channelMatrix(source)
                routingModal.open()
            }
            onDisconnectRequested: (source, kind) => {
                const row = MixService.rosterRow(source)
                if (row < 0)
                    return
                root.disconnectRoute(kind, root.editBusIndex, row)
                MixService.forget(source)
            }
        }

        Row {
            width: parent.width
            visible: !root.busDialogIsAdd
            AppButton {
                text: qsTr("Delete Bus")
                variant: "danger"
                onClicked: {
                    BusListModel.deleteBus(root.editBusIndex)   // the operator's delete: its notice offers the Undo
                    root.busDialogOpen = false
                }
            }
        }
    }

    // ---- Add Source dialog (VGRPresenter · Settings · Audio & Video · Add) ----
    ModalCard {
        id: addSourceDialog
        objectName: "selfTestAddSourceDialog"
        shown: root.addSourceShown
        title: qsTr("Add source")
        subtitle: qsTr("Choose sound or picture, then where it comes from.")
        cardWidth: 640
        saveText: qsTr("Add Source")
        // Same cancel-leaks-the-tap bug as Edit Audio's dialog above — see
        // its comment.
        onCancelled: {
            root.addSourceShown = false
            root.syncAudioMeters()   // Cancel must release the dialog's tap
        }
        onAccepted: root.submitAddSource()

        // Audio/Video type toggle — presets which column's + Add opened it,
        // stays switchable here (the reference's tab pair).
        Row {
            id: sourceTypeRow
            width: parent.width
            spacing: 10

            Repeater {
                model: [
                    { key: "audio", label: qsTr("Audio"), glyph: "mic", note: qsTr("Microphones, mixers and sound sources") },
                    { key: "video", label: qsTr("Video"), glyph: "camera", note: qsTr("Cameras, screens, NDI and media") }
                ]
                delegate: ChoiceCard {
                    id: sourceTypeCard
                    required property var modelData
                    objectName: "selfTestSourceType_" + sourceTypeCard.modelData.key
                    width: (sourceTypeRow.width - sourceTypeRow.spacing) / 2
                    glyph: sourceTypeCard.modelData.glyph
                    tint: sourceTypeCard.modelData.key === "audio" ? Theme.wireAudio : Theme.accentLight
                    title: sourceTypeCard.modelData.label
                    note: sourceTypeCard.modelData.note
                    selected: root.addSourceType === sourceTypeCard.modelData.key
                    onPicked: {
                        root.addSourceType = sourceTypeCard.modelData.key
                        root.addSourceKind = sourceTypeCard.modelData.key === "audio" ? "device" : "camera"
                    }
                }
            }
        }

        FormSection {
            width: parent.width
            title: qsTr("Input")
            visible: root.addSourceType === "audio"

            Column {
                width: parent.width
                spacing: Theme.space4

                KindRailRow {
                    width: parent.width
                    current: root.addSourceKind
                    choices: root.audioKinds || []
                    onPicked: (key) => {
                        // Remember this kind's pick, restore the new
                        // kind's last one — see editAudioSublabelByKind.
                        const buf = Object.assign({}, root.addSourceSublabelByKind || ({}))
                        buf[root.addSourceKind] = root.addSourceSublabel
                        root.addSourceSublabelByKind = buf
                        root.addSourceKind = key
                        root.addSourceSublabel = buf[key] !== undefined ? buf[key] : ""
                    }
                }

                // Pro-audio form — the reference layout (Name / Source on
                // the shared label rail, Delay, Volume, Channels).
                NdiRuntimeNotice {
                    width: parent.width
                    active: root.addSourceKind === "ndi"
                }

                ProAudioForm {
                    width: parent.width
                    nameText: root.addSourceName
                    onNameEdited: (t) => root.addSourceName = t
                    sourceLabel: qsTr("Source")
                    sourceValue: root.addSourceSublabel
                    sourceOptions: root.audioSourceOptions(root.addSourceKind)
                    sourceIsLink: root.addSourceKind === "link"
                    linkNote: root.linkNote
                    linkNoteIsProblem: root.linkNoteIsProblem
                    onLinkTyped: (t) => root.typeLink("addAudio", t)
                    onSourcePicked: (v) => {
                        root.addSourceSublabel = root.resolveAudioSourcePick(v, root.addSourceSublabel, "addSourceAudio")
                    }
                    delayMs: root.addSourceDelayMs
                    volume: root.addSourceLevel
                    muted: root.addSourceMuted
                    channels: root.addSourceEffectiveChannels
                    meterLevels: root.audioMeterLevels
                    meterLayout: root.audioMeterLayout
                    // Add dialog: knobs live in the buffered state until the
                    // row is submitted (same contract as every other field).
                    gainFor: function(i) {
                        return root.addSourceGains.length > i ? root.addSourceGains[i] : 1.0
                    }
                    onChannelGainEdited: (i, g) => {
                        while (root.addSourceGains.length <= i)
                            root.addSourceGains.push(1.0)
                        root.addSourceGains[i] = g
                        // An OPEN level is this side's trim (a close is not): the
                        // same rule the models' setChannelGain applies.
                        if (!Db.isChannelOff(g))
                            root.rememberAddSourceTrim(i, g)
                    }
                    channelTrimFor: function(i) {
                        return root.addSourceTrims.length > i ? root.addSourceTrims[i] : 0.0
                    }
                    channelOnFor: function(i) {
                        return !Db.isChannelOff(root.addSourceGains.length > i
                                                ? root.addSourceGains[i] : 1.0)
                    }
                    onChannelToggled: (i, on, gain) => {
                        const next = root.addSourceGains.slice()
                        while (next.length <= i)
                            next.push(1.0)
                        next[i] = gain
                        root.addSourceGains = next
                        if (!Db.isChannelOff(gain))
                            root.rememberAddSourceTrim(i, gain)
                    }
                    onDelayEdited: (ms) => root.addSourceDelayMs = ms
                    onVolumeEdited: (v) => root.addSourceLevel = v
                    onChannelsEdited: (n) => root.addSourceChannels = n
                    onRoutingClicked: {
                        // Add: no row yet — load the buffered state.
                        routingModalFor = "add"
                        routingModal.showPatch = root.addSourceType === "audio"
                        routingModal.sourceChannels = root.addSourceEffectiveChannels === 1 ? 1 : 2
                        routingModal.matrix = root.addSourceMatrix
                        routingModal.channelCount = root.addSourceEffectiveChannels
                        routingModal.inputName = root.addSourceName !== ""
                                ? root.addSourceName : qsTr("New source")
                        routingModal.autoRoute = root.addSourceRoutingAuto
                        routingModal.routes = root.addSourceRoutes
                        routingModal.open()
                    }
                }
            }
        }

        // Video-only fields (same fields, no meter/dial/effects).
        FormSection {
            width: parent.width
            title: qsTr("Input")
            bodySpacing: Theme.space4
            visible: root.addSourceType === "video"

            KindRailRow {
                width: parent.width
                current: root.addSourceKind
                choices: root.videoKinds || []
                onPicked: (key) => {
                    // Remember this kind's pick, restore the new
                    // kind's last one — see editAudioSublabelByKind.
                    const buf = Object.assign({}, root.addSourceSublabelByKind || ({}))
                    buf[root.addSourceKind] = root.addSourceSublabel
                    root.addSourceSublabelByKind = buf
                    root.addSourceKind = key
                    root.addSourceSublabel = buf[key] !== undefined ? buf[key] : ""
                    root.addSourceVideoMode = ""
                }
            }

            NdiRuntimeNotice {
                width: parent.width
                active: root.addSourceKind === "ndi"
            }

            ProAudioForm {
                width: parent.width
                nameText: root.addSourceName
                onNameEdited: (t) => root.addSourceName = t
                namePlaceholder: qsTr("e.g. “Cam 3 · Aisle”")
                sourceLabel: qsTr("Source")
                sourceFieldObjectName: "selfTestAddSourceSourceField"
                sourcePlaceholder: root.addSourceKind === "camera" && root.engineVideoDevices.length === 0
                                   ? qsTr("No camera found")
                                   : qsTr("Pick a source")
                sourceValue: root.addSourceSublabel
                sourceOptions: root.videoSourceOptions(root.addSourceKind)
                sourceIsLink: root.addSourceKind === "link"
                linkNote: root.linkNote
                linkNoteIsProblem: root.linkNoteIsProblem
                onLinkTyped: (t) => root.typeLink("addVideo", t)
                onSourcePicked: (v) => {
                    root.addSourceSublabel = root.resolveVideoSourcePick(v, root.addSourceSublabel, "addSourceVideo")
                    // A new device is a new capability set — the old mode
                    // pick may not exist on it.
                    root.addSourceVideoMode = ""
                }
                showDelay: false
                showVolume: root.videoKindHasAudio(root.addSourceKind)
                showChannels: root.videoKindHasAudio(root.addSourceKind)
                percentVolume: root.storedKind(root.addSourceKind) === "media"
                volume: root.addSourceLevel
                muted: root.addSourceMuted
                channels: 2
                meterLevels: {
                    void root.audioMeterList
                    return root.videoLiveLevels(root.addSourceSublabel, root.addSourceKind,
                                                root.addSourceMuted, 100)
                }
                meterLayout: root.meterLayoutFor(root.addSourceSublabel, "stereo")
                onVolumeEdited: (v) => root.addSourceLevel = v
                onMutedToggled: root.addSourceMuted = !root.addSourceMuted
            }

            // ---- Preview — the SHARED VideoPreviewPane component (the
            VideoPreviewPane {
                width: parent.width
                showHint: false
                paneObjectName: "selfTestPreviewPane"   // the ADD dialog's pane — the grab target
                active: addSourceDialog.shown           // closed dialog = camera released
                kind: root.storedKind(root.addSourceKind)
                mediaSource: root.addSourceKind === "link" && root.addSourceSublabel === root.linkGood
                             ? root.addSourceSublabel : ""
                // Camera/screen/NDI go live (a real tap); media stays
                // decorative (no live tap exists for a file pick).
                previewLabel: root.addSourceKind === "camera" || root.addSourceKind === "screen"
                              || root.addSourceKind === "ndi"
                              ? root.addSourceSublabel : ""
                muted: root.addSourceMuted
                mode: root.addSourceVideoMode
                modes: root.videoModesFor(root.addSourceSublabel)
                maxFps: root.videoMaxFpsFor(root.addSourceSublabel)
                onMutedToggled: root.addSourceMuted = !root.addSourceMuted
                onModePicked: (m) => root.addSourceVideoMode = m
            }
        }

        // Effects rack — audio only, shared component, same as Edit's.
        FormSection {
            width: parent.width
            visible: root.addSourceType === "audio"

            AudioEffectsPanel {
                id: addFxPanel
                width: parent.width
                effects: root.addSourceEffects
                selectedKey: root.addSourceSelectedEffect
                // Same reveal-on-select as the Edit dialog.
                onEffectSelected: (key) => {
                    root.addSourceSelectedEffect = key
                    if (key !== "") addSourceDialog.revealItem(addFxPanel)
                }
                onEffectToggled: (key, enabled) => {
                    root.addSourceEffects = root.addSourceEffects.map((e) =>
                        e.key === key ? Object.assign({}, e, { enabled: enabled }) : e)
                }
                onEffectValueMoved: (key, v) => {
                    root.addSourceEffects = root.addSourceEffects.map((e) =>
                        e.key === key ? Object.assign({}, e, { value: v }) : e)
                }
                onEqBandMoved: (slot, gainDb) => {
                    root.addSourceEffects = root.addSourceEffects.map((e) => {
                        if (e.key !== "eq")
                            return e
                        const gains = Array.from(e.gains)
                        gains[slot] = gainDb
                        return Object.assign({}, e, { gains: gains })
                    })
                }
            }
        }
    }
}
