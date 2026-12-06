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
    cardWidth: 640
    saveText: qsTr("Done")

    // What the speakers were set to before the first change made in this sitting.
    property var before: null
    property string selectedEffect: ""
    property var meters: [0, 0]
    // The form is built afresh each time it opens, so its channel rows start from the saved values.
    property bool built: false

    readonly property var deviceOptions: {
        const out = [{ label: qsTr("System default"), value: "" }]
        const list = EngineBridge.audioDevices
        let found = SpeakerService.device === ""
        for (let i = 0; i < list.length; ++i) {
            const d = list[i]
            if (d.isInput === true)
                continue
            // Some device lists cut a long name at 31 characters; say that it goes on.
            const name = String(d.label)
            out.push({ label: name.length >= 31 && !name.endsWith(")") ? name + "…)" : name, value: name })
            if (String(d.label) === SpeakerService.device)
                found = true
        }
        if (!found)
            out.push({ label: qsTr("%1 (not connected)").arg(SpeakerService.device),
                       value: SpeakerService.device })
        return out
    }
    readonly property string deviceLabel: {
        const options = root.deviceOptions
        for (let i = 0; i < options.length; ++i)
            if (options[i].value === SpeakerService.device)
                return options[i].label
        return ""
    }

    function openSettings() {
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

    onCancelled: {
        if (root.before !== null)
            SpeakerService.restore(root.before)
        root.close()
    }
    onAccepted: root.close()

    Timer {
        interval: 66
        repeat: true
        running: root.shown
        onTriggered: root.meters = SpeakerService.meterLevels()
    }

    Item { width: 1; height: Theme.space2 }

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
                SpeakerService.setDevice(v)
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

    AudioEffectsPanel {
        id: effectsPanel
        width: parent.width
        effects: SpeakerService.effects
        selectedKey: root.selectedEffect
        onEffectSelected: (key) => {
            root.selectedEffect = key
            if (key !== "")
                root.revealItem(effectsPanel)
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

    Text {
        width: parent.width
        text: qsTr("A video or audio file on air plays straight to the device: it follows the device and the volume, not the delay, the channels or the effects.")
        wrapMode: Text.WordWrap
        color: Theme.textMuted
        font.family: Theme.fontFamily
        font.pixelSize: Theme.textXs
    }
}
