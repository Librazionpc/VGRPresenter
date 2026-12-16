import QtQuick
import VGRPresenterUI
import "."

// Routing · Speakers · Edit: the Edit Audio Input form, pointed at the speakers.
// Every change is heard at once; Cancel puts back what was there before.
ModalCard {
    id: root
    objectName: "selfTestSpeakerDialog"

    title: qsTr("Edit Speakers")
    subtitle: qsTr("What you hear in the room. Recordings and NDI feeds are not changed.")
    cardWidth: 960
    saveText: qsTr("Done")

    // What the speakers were set to before the first change made in this sitting.
    property var before: null
    property string selectedEffect: ""
    property var meters: [0, 0]
    // The form is built afresh each time it opens, so its channel rows start from the saved values.
    property bool built: false

    // -1 = the Speakers card; otherwise the roster row of the SPEAKER output being edited. Its device is the
    // row's own (a device id), kept in `outputDevice`; the Speakers card keeps a device NAME in SpeakerService.
    property int outputRow: -1
    property string outputDevice: ""
    property string beforeDevice: ""
    readonly property bool forOutput: root.outputRow >= 0
    readonly property string chosenDevice: root.forOutput ? root.outputDevice : SpeakerService.device

    readonly property var deviceOptions: {
        // Re-read each time the dialog opens: who holds which device may have changed since.
        Deps.on(root.built)
        const list = EngineBridge.audioDevices
        const used = SpeakerService.devicesInUse(root.outputRow, !root.forOutput)
        // A device somebody else plays on is shown, named and not pickable.
        let defaultHolder = undefined
        if (!root.forOutput)
            for (let i = 0; i < list.length; ++i)
                if (list[i].isInput !== true && list[i].isDefault === true)
                    defaultHolder = used[String(list[i].label)]
        const out = [root.forOutput ? { label: qsTr("Choose a device"), value: "" }
                     : defaultHolder === undefined || root.chosenDevice === ""
                       ? { label: qsTr("System default"), value: "" }
                       : { label: qsTr("System default — used by %1").arg(defaultHolder), value: "", disabled: true }]
        let found = root.chosenDevice === ""
        for (let i = 0; i < list.length; ++i) {
            const d = list[i]
            if (d.isInput === true)
                continue
            // Some device lists cut a long name at 31 characters; say that it goes on.
            const name = String(d.label)
            const value = root.forOutput ? String(d.id === undefined ? "" : d.id) : name
            if (value === "")
                continue
            const shown = name.length >= 31 && !name.endsWith(")") ? name + "…)" : name
            const holder = used[value]
            out.push({ label: holder === undefined ? shown : qsTr("%1 — used by %2").arg(shown).arg(holder),
                       value: value, disabled: holder !== undefined && value !== root.chosenDevice })
            if (value === root.chosenDevice)
                found = true
        }
        if (!found)
            out.push({ label: qsTr("%1 (not connected)").arg(root.chosenDevice),
                       value: root.chosenDevice })
        return out
    }
    readonly property string deviceLabel: {
        const options = root.deviceOptions
        for (let i = 0; i < options.length; ++i)
            if (options[i].value === root.chosenDevice)
                return options[i].label
        return ""
    }

    // `row` is a SPEAKER output's roster row; leave it out for the Speakers card.
    function openSettings(row) {
        root.outputRow = row === undefined ? -1 : Number(row)
        if (root.forOutput) {
            const o = OutputListModel.getOutput(root.outputRow)
            root.outputDevice = String(o.audioDevice || "")
            root.beforeDevice = root.outputDevice
            root.title = qsTr("Edit %1").arg(String(o.name || qsTr("speaker")))
            root.subtitle = qsTr("Pick the device it plays on, then its volume and effects. Wire a bus to it in Routing.")
            SpeakerService.useOutput("out:" + String(o.id))
            MixService.open("out:" + String(o.id))
        } else {
            root.title = qsTr("Edit Speakers")
            root.subtitle = qsTr("What you hear in the room. Recordings and NDI feeds are not changed.")
            SpeakerService.useOutput("")
            MixService.open("out:speakers")
        }
        mix.selected = ""
        EngineBridge.refreshAudioDevices()
        SpeakerService.reload()
        root.before = null
        root.selectedEffect = ""
        root.built = false
        root.built = true
        root.open()
    }
    // Called ahead of every change.
    function remember() {
        if (root.before === null)
            root.before = SpeakerService.snapshot()
    }
    function pickDevice(value) {
        if (!root.forOutput) {
            SpeakerService.setDevice(value)
            return
        }
        root.outputDevice = value
        OutputListModel.setAudioDevice(root.outputRow, value)
        RoutingService.refresh()
    }
    // Back to the Speakers card, so nothing else that reads the service finds it pointed at an output.
    function finish() {
        MixService.close()
        mix.selected = ""
        root.close()
        SpeakerService.useOutput("")
        root.outputRow = -1
    }

    onCancelled: {
        if (root.before !== null)
            SpeakerService.restore(root.before)
        MixService.revert()
        if (root.forOutput && root.outputDevice !== root.beforeDevice)
            root.pickDevice(root.beforeDevice)
        root.finish()
    }
    onAccepted: root.finish()

    Timer {
        interval: 66
        repeat: true
        running: root.shown
        onTriggered: root.meters = root.forOutput ? [0, 0] : SpeakerService.meterLevels()
    }

    // What feeds these speakers, each with its own settings; "Overall" is the speakers' own.
    SourceMixPanel {
        id: mix
        width: parent.width
        onRevealRequested: (item) => root.revealItem(item)

        overall: Component {
            Column {
                spacing: Theme.space4

                FormSection {
                    width: parent.width
                    title: qsTr("Sound")

                    Loader {
                        width: parent.width
                        active: root.built && SpeakerService.loaded
                        sourceComponent: ProAudioForm {
                            showName: false
                            showRouting: false
                            sourceLabel: qsTr("Plays on")
                            sourceFieldObjectName: "selfTestSpeakerDevice"
                            sourceValue: root.deviceLabel
                            sourceOptions: root.deviceOptions
                            onSourcePicked: (v) => {
                                root.remember()
                                root.pickDevice(v)
                            }
                            delayMs: SpeakerService.delayMs
                            onDelayEdited: (ms) => {
                                root.remember()
                                SpeakerService.setDelayMs(ms)
                            }
                            percentVolume: true
                            volume: SpeakerService.level
                            onVolumeEdited: (v) => {
                                root.remember()
                                SpeakerService.setLevel(v)
                            }
                            channels: 2
                            channelsEditable: false
                            meterLevels: root.meters
                            meterLayout: "stereo"
                            gainFor: function(i) { return SpeakerService.channelGain(i) }
                            channelTrimFor: function(i) { return SpeakerService.channelTrim(i) }
                            channelOnFor: function(i) {
                                Deps.on(SpeakerService.revision)
                                return !Db.isChannelOff(SpeakerService.channelGain(i))
                            }
                            onChannelGainEdited: (i, g) => {
                                root.remember()
                                SpeakerService.setChannelGain(i, g)
                            }
                            onChannelToggled: (i, on, gain) => {
                                root.remember()
                                SpeakerService.setChannelGain(i, gain)
                            }
                        }
                    }
                }

                FormSection {
                    id: effectsSection
                    width: parent.width   // no title: the effects panel brings its own heading

                    AudioEffectsPanel {
                        width: parent.width
                        effects: SpeakerService.effects
                        selectedKey: root.selectedEffect
                        onEffectSelected: (key) => {
                            root.selectedEffect = key
                            if (key !== "")
                                root.revealItem(effectsSection)
                        }
                        onEffectToggled: (key, enabled) => {
                            root.remember()
                            SpeakerService.setEffectEnabled(key, enabled)
                        }
                        onEffectValueMoved: (key, v) => {
                            root.remember()
                            SpeakerService.setEffectValue(key, v)
                        }
                        onEqBandMoved: (slot, gainDb) => {
                            root.remember()
                            SpeakerService.setEqBand(slot, gainDb)
                        }
                    }
                }

                FieldNote {
                    width: parent.width
                    visible: !root.forOutput
                    text: qsTr("A file on air whose sound is wired to the Speakers follows these settings too. The delay holds back sound only, not the picture.")
                }
            }
        }
    }
}
